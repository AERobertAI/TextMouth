# Building the iOS app
<!-- id: building-ios-app; keys: TextMouthiOS, iPhone app, simulator, xcodebuild, typecheck; src: project.yml, Makefile -->

Part of [TextMouth's documentation](../../README.md).

## The iOS app
<!-- id: ios-app; keys: TextMouthiOS target, second app target, LAME_iOS, liblouis_iOS, Platform/iOS, scheme; src: project.yml, TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme, TextMouth/Platform/iOS/Info.plist -->

project.yml defines two apps over one source folder.
`TextMouth` is the Mac app, which every other target and command on this page builds.
`TextMouthiOS` is the iOS app, added in phase 0 of the iOS port (see [The two apps and the platform folders](../architecture/platforms.md)):

- It compiles the TextMouth source folder less `TextMouth/Platform/macOS/` and the Mac's `TextMouth/Resources/`, so it compiles the files both apps share and `TextMouth/Platform/iOS/`.
- It is the product TextMouth, with the module name TextMouth, for iOS 26.0, and has a bundle identifier of its own, `com.textmouth.TextMouth.iOS`.
  It takes the one Swift package (ZIPFoundation), the vendored SwiftSoup and cmark-gfm through library targets of their own (SwiftSoup_iOS and CMarkGFM_iOS), the `_iOS` twins of the six libraries ([The libraries](../architecture/libraries.md)), and its own builds of the four C libraries it links.
  They are `LAME_iOS`, `ObjCExceptionCatcher_iOS`, `liblouis_iOS`, TextMouthBrailleLibrary_iOS (the braille translation, DR34), and FFmpeg_iOS (FFmpeg with TextMouth's session, FMT54; see [The FFmpeg build](building.md#the-ffmpeg-build)).
  The file project.yml defines each library, SwiftSoup included, once, as a target template, and builds it for each platform; the Mac targets' settings are as they were.
- It has no helper program, since iOS lets an app start none, so it runs liblouis and FFmpeg's session inside the app (see [The translator on the iPhone](../architecture/state/imports-braille-tables.md#the-translator-on-the-iphone)).
  Its liblouis tables are one BrailleTables.pack, which the build phase "Pack braille tables" writes and `make check` holds to a size limit, and which the app unpacks into its Caches at first use (see [Braille table pack](../architecture/state/braille-table-pack.md)).
- It is the iPhone app: the Library, the reader, Settings, and importing, built from research/IOS-INTERFACE-SPEC-2026-11-07.md (see [The two apps and the platform folders](../architecture/platforms.md)).
  Nothing has run on a phone.
- Its scheme, `TextMouthiOS`, is committed.
  The Mac's scheme, `TextMouth`, is committed too: `make build` and the tests use it, it builds the Mac app and its libraries, and it runs both Mac test bundles (see [Testing the libraries](testing-libraries.md)).
- Xcode builds it only once its iOS platform is downloaded (see [What you need](building.md)).
  Until then, `make typecheck-ios` is how its code is checked.
- Building it for the simulator is the next section.

## The type-check and projection targets
<!-- id: type-check-projection-targets; keys: typecheck-ios, typecheck-mac, typecheck-tests, mac-projection, CENSUS, SwiftPM probe package, build/typecheck; src: Scripts/ios/typecheck.py, Scripts/ios/mac-projection.py, Makefile, Scripts/agents/heavy_lock.py, Scripts/agents/project_sources.py -->

These `make` targets run scripts in `Scripts/ios` on committed work.
Commit first and rerun after a later commit because `typecheck.py` takes a `git archive` of the commit it sees at the start.

- **`make typecheck-ios`** copies the committed sources of HEAD into a work folder of its own, writes a Swift package around them, and builds it with SwiftPM and the iOS SDK, for iOS 26.0, compiling the sources the iOS app compiles and linking its four C libraries.
  It never changes the repository.
  Xcode 27's compiler colors and links its diagnostics even in a log file, so `typecheck.py` strips those escapes before it matches them.
  It builds no FFmpeg: its package links a C stand-in for the session's functions, written against the session's real header (see [The FFmpeg build](building.md#the-ffmpeg-build)).
  A clean run means the iOS app's sources compile and link; because it builds a package of its own and not the Xcode target, it does not test the target's build settings.
  The package has a target for each library of `Scripts/layers/layers.conf`, from its folders and on the libraries below it, and the app on top of them; cmark-gfm is two targets of the package, from `Vendor/swift-cmark`.
  Its Debug build gives each library the flag that makes a print by reflection an error ([No reflection metadata](../architecture/libraries.md#no-reflection-metadata)), so such a line fails here as it does in Xcode.
  It takes about two minutes once it has the lock.
  `CENSUS=1` reads each `import AppKit` as `import UIKit` in the copy, so that a file does not stop at "no such module 'AppKit'" and every AppKit name left in it is reported; it counts what is left, and is not what the app must pass.
  The run without it is the strict one.
  [`make l10n-sync`](localization.md#how-the-sync-reads-the-code) reads the code directly and needs no type-check.
- **`make typecheck-mac`** does the same for the Mac: the sources the Mac app compiles, built and linked in about two minutes, without xcodebuild or the hosted tests.
  It ends BUILD SUCCEEDED when the Mac app's code compiles and links.
- **`make typecheck-tests`** is `make typecheck-mac` with the Mac's hosted test target in the package, and the host-free one, `TextMouthModuleTests`, after it.
  It copies the folder `TextMouthProductionTests` and the files `project.yml` lists for that target from `TextMouthTests/Sources/Tests` into one target of the probe package and builds it with `swift build --target TextMouthProductionTests`.
  `Scripts/agents/project_sources.py` reads which files a target compiles from outside its folder, listed alone, by `path:`, or in a listed folder (TL61), and stops the check with the line number on a form it cannot read.
  It compiles the app and the tests, links each test bundle (`swift build --target` does on Xcode 27.2), and runs no test; each build must end `Build complete!` on its own, so a bundle that does not link, or a build stopped by an error it cannot place in a file, fails the run.
  An error in a listed file is reported under the file's repository path.
  `REF=<commit>` checks that commit (default HEAD) from any worktree, so an agent can check its branch before asking for a train.
  It uses `build/typecheck/macos-tests/` and takes the heavy-work lock itself, so never wrap it in `run_locked.py`.
  After the wait, allow about four minutes when most tests recompile, six from a cold start and seconds when nothing changed.
- **`make typecheck-ios-tests`** is the same for the iPhone's unit bundle: it compiles `TextMouthiOSTests` and the Mac test files it shares for iOS (read through `project_sources.py`, as the no-sound check reads them), and its interface bundle `TextMouthiOSUITests`, and takes the lock itself.
  **`make typecheck-tests-census`** counts which of the Mac's tests compile for the iPhone (slow; it writes `census.md`).
  Both are described in [Testing the iPhone app](testing-iphone.md).
- **`make mac-projection BASE=main`** compares, for each Swift file the Mac compiles that HEAD changes since BASE (`HEAD=` names another ref), what the Mac compiles of the old text and of the new.
  A file moved into `Platform/macOS`, Mac code wrapped in `#if os(macOS)`, and a platform alias or helper that is exactly the old type or expression on the Mac all count as unchanged.
  It prints the number of files changed, the number unchanged for the Mac, and the number with a real change, and with `DIFF=1` the lines that remain in each of those.
  It changes nothing and writes no file.
  It is for a change that must leave the Mac's behavior as it was: the aim is no real change, or only lines a reviewer can defend one by one.

Each completed type-check prints its result and writes it under `build/typecheck/results/` in the main checkout, which git ignores, in a folder named for the agent, platform, mode, commit and time.
The folder holds `summary.md` (the result, the errors and warnings in the app, the link, how each build ended, the errors by file, and the kinds of error), `errors.txt`, `warnings.txt`, and `build.log`, and the last line of the output names it.
While waiting for disk under [the heavy-work lock](heavy-work-lock.md), `typecheck.py` can remove unused work folders, including those it will have to rebuild, but always keeps `results/`.
A run exits with status 0 when every build succeeded, 1 when any failed, 2 when it could not set up, 3 when the lock stayed busy or the Mac stayed short of disk or memory for the whole wait, and 4 when it was stopped to protect the Mac (see [the heavy-work lock](heavy-work-lock.md)).

## Builds on GitHub Actions
<!-- id: builds-github-actions; keys: TestBuild, test-build.yml, tests.yml, run-on-runner.py, github_run.py, shards, actions/cache, setup-xcode; src: .github/workflows/test-build.yml, .github/workflows/tests.yml, .github/workflows/check.yml, .github/actions/setup-xcode/action.yml, Scripts/agents/run-on-runner.py, Scripts/agents/test_command.py, Scripts/agents/run-ios-build.py, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/github_run.py, Scripts/agents/build-train.py, Scripts/agents/run_suite.py, Scripts/agents/restore_mtimes.py, Scripts/agents/shard.py, Scripts/agents/plan_shards.py, Scripts/agents/merge_shards.py, Scripts/agents/runner-skips.conf -->

**Builds on GitHub Actions.**
The compiling and testing run on GitHub Actions, which spares this Mac's CPU.
The repository is public (`github.com/AERobertAI/TextMouth`), and free hosted runners are used.
- **What runs there.**
  `.github/workflows/test-build.yml` runs for a push to the branch `TestBuild`, and for nothing else: not a pull request, not a fork.
  It only calls `.github/workflows/tests.yml`, which holds the jobs and which `check.yml` calls too (so the repository has one way to run its suite on GitHub), and the local action `.github/actions/setup-xcode` holds the toolchain pins once.
  A job:
  - selects Xcode 27.2 on the `xcode-27` image;
  - installs XcodeGen 2.49.0 (checked against its published digest);
  - runs `make generate`;
  - and then `Scripts/agents/run-on-runner.py`, which reads the request file `.github/test-request.json` in the pushed tree and runs what it names: areas and classes through `Scripts/test/run-area.py`, or the full suite.

  Both commands come from `Scripts/agents/test_command.py`, the one place the local train, `run_suite.py`, and the runner take them from.
  The app is not signed (`CODE_SIGNING_ALLOWED=NO`), as in every test run, since a runner has no signing identity.
  The job has a token that may only read, no secrets, GitHub's own actions pinned to full commit hashes, a limit of 100 minutes for each job (the runner script stops the tests at 80, so their results are still written), and one run at a time: a newer push cancels the older run.
  The shared workflow has four jobs: a Linux job that plans the shards, one macOS job per shard, a macOS job that builds the iPhone app and runs its interface tests, and a Linux job that joins the results.
  The iPhone job (`Scripts/agents/run-ios-build.py`) runs `xcodebuild build-for-testing` on the `TextMouthiOS` scheme for a generic iOS Simulator destination, which compiles the app and both of its test bundles (`TextMouthiOSTests` and `TextMouthiOSUITests`) without signing or running a test.
It names the runner's own architecture (`ARCHS=arm64`), since both would compile every file twice.
  It writes `ios-summary.txt`, `ios-errors.txt` (each error as `path:line:col: error: message`, repository-relative), and `ios.log`, and its errors are a result, not a failure: they never decide whether the tests passed.
  A request that says `"ios": false` leaves it out.
  Then `Scripts/agents/run-ios-ui-tests.py` runs the unit tests (`TextMouthiOSTests`: its own and the many it shares with the Mac, which make no sound) and then the interface tests (`TextMouthiOSUITests`) in an iPhone 17 simulator on the image's iOS 27.2 runtime.
  Each bundle has an `xcodebuild` run of its own, and the unit tests that write with the voices another before the interface run, for [a new simulator's first minutes](testing-iphone.md#a-new-simulators-first-minutes).
  It does so when the request asks for them (every full suite, the phone area, or a class of either bundle).
  The interface tests press Play and type as a person does, which is why the iPhone tests run there and not here: no iPhone test of either bundle needs a simulator on this Mac.
  It writes `ios-ui-summary.txt` (the unit tests and the interface tests counted apart) and `ios-ui.log`.
  A failed or missing iPhone test fails the iPhone job and never the Mac tests' verdict (see [Tests on GitHub Actions](testing-github.md)).
### The Mac's push, the caches, and what to keep
<!-- id: github-mac-push-caches-keep; keys: github_run.py, TestBuild push, refspec, actions/cache, restore_mtimes.py, shards; src: Scripts/agents/github_run.py, Scripts/agents/build-train.py, Scripts/agents/run_suite.py, Scripts/agents/restore_mtimes.py, Scripts/agents/shard.py, Scripts/agents/plan_shards.py, Scripts/agents/merge_shards.py, .github/workflows/tests.yml, .github/workflows/test-build.yml; status: incomplete; issues: TL09 -->

- **What the Mac does.**
  `build-train.py run --remote` (and `loop --remote`) merges the requests here, pushes the merged tree plus the request to `TestBuild` with `--force`, waits for that commit's run, and reads the result; `run_suite.py --remote COMMIT NAME LOG` does it for the full suite.
  `Scripts/agents/github_run.py` is the Mac's side:
  - it makes the commit with git's plumbing in a temporary index (no checkout is touched);
  - refuses a tree holding a path under `build/`, `humanQuestions/`, or `humanReports/`;
  - waits (up to 390 minutes, asking GitHub every 30 seconds) while a run is queued or going on `TestBuild`, because a newer push cancels the run before it;
  - and fails with a sentence naming that run, having pushed nothing, if it is still there then (the train puts its requests back, like any failed push);
  - pushes only `<commit>:refs/heads/TestBuild`;
  - finds the run by its SHA;
  - and downloads the artifact `test-build-results`.

  Nothing but `TestBuild` is ever pushed, and the commit holds only what git tracks.
- **Why a run is quick.**
  Three things keep it short.
  The build products are kept between runs with `actions/cache`.
  Each job restores the newest cache for this Xcode, and `Scripts/agents/restore_mtimes.py` gives every tracked file a time taken from its own git blob hash, so the same text has the same time in every run, whichever run built the products.
  A fresh checkout would otherwise make Xcode compile everything again.
  The manifest saved beside the products now only names the files that differ, for the run's page.
  A warm build took about 2 minutes against 8 cold (the cache is about 640 MB, and the first shard of each run saves it).
  The repository's cache is at GitHub's 10 GB limit, with one iPhone build cache of about 600 MB for each commit, so GitHub evicts the older ones and a build may come up cold (TL09).
  To see where a job's minutes go, a request sent by hand may carry `diagnose`, `audio_probe`, `ax_probe`, or `parallel_workers` (see [Tests on GitHub Actions](testing-github.md)).
  A long request runs as up to four jobs side by side, each with its share of the test classes (`Scripts/agents/shard.py` deals them out by their times on the runner in `class-times.json`; `plan_shards.py` starts the jobs; `merge_shards.py` joins their results into the one artifact the Mac reads).
  And a test that waits for something the runner lacks fails after 2 minutes (xcodebuild rounds to the minute), or is left out (`Scripts/agents/runner-skips.conf`).
  [Tests on GitHub Actions](testing-github.md) has the details and the times.
  A cache can go stale: a train once failed to link symbols that its sources held.
  Deleting the Mac caches with `gh api -X DELETE repos/AERobertAI/TextMouth/actions/caches?key=<key>` fixed it.
- **What the user must keep.**
  Actions stays enabled for the repository; the workflow's token needs no setting.
  The workflow lives on `TestBuild` as pushed, so it works before it is merged into main; `gh run list --workflow` looks a file up on the default branch, which is why `github_run.py` finds the run by workflow name and commit instead.

### A cache made on another runner image
<!-- id: runner-module-cache-stamp; keys: module cache, toolchain stamp, stale module, module file not found, module.modulemap, ModuleCache.noindex, retry, ImageVersion; src: Scripts/agents/runner_module_cache.py, Scripts/agents/run-ios-build.py, Scripts/agents/run-on-runner.py, Scripts/agents/build-train.py, Scripts/agents/tests/test_bytecode_policy.py -->

GitHub rolls a new macOS image out over days, so a job can restore a build cache that the other image made.
Clang's module caches in it record the time of the toolchain's `module.modulemap`, and the build fails with "has been modified since the module file", an error that names no file of the repository.
The build database can also claim a precompiled module that is not in the folder, which fails the build with "module file ... not found", a precompiled module file.
Xcode 27's explicit modules add a third failure, "Failed to query serialized dependencies at '...scan'", a dependency scan (a `.scan` file) that the database counts as done and the folder lacks.
`Scripts/agents/runner_module_cache.py` is the cure, used by `run-ios-build.py` and `run-on-runner.py` (the Mac shards), on a GitHub runner only:

- Before a build, `prepare` compares the stamp `toolchain-stamp.json` with this runner's.
  The stamp is kept in the derived-data folder, so it is saved with the cache, and holds the image's version (GitHub's ImageVersion variable), `xcodebuild -version`, and the time of that `module.modulemap`.
- A missing stamp, a different one, or none of this runner's facts being known empties five folders and writes the new stamp:
  - ModuleCache.noindex and SDKStatCaches.noindex;
  - Build/Intermediates.noindex/ExplicitPrecompiledModules and PrecompiledHeaders;
  - and Build/Intermediates.noindex/SwiftExplicitPrecompiledModules, the Swift driver's modules for the SDK, the toolchain, and the repository.
  The compiled objects, the build database, and the package checkouts stay, so this is no clean build.
- A build that still fails with the stale error is tried once more, after emptying the same folders, in what is left of its time limit.
  The iPhone build needs 1 minute left, and a Mac shard 5 minutes and no test suite started.
- The "module file ... not found" and missing-scan errors are not cured by emptying those folders, because the build database still claims what was removed.
  On a runner, the iPhone build's retry for any cache failure starts from an empty derived-data folder, as the device build does, and writes the stamp again; off a runner it only empties the caches.
  A Mac shard looks only for the stale error.
- The iPhone build's `ios-summary.txt` then has a `Retried:` line, and a Mac shard's `summary.md` a `Module caches:` line.
  When the build's only errors are cache failures of any kind, the train's summary and its board post say the module cache failed the build, not the branch's code, and that nothing is to fix in any file; a real error beside one is shown as an error.
- A Mac shard's retry first moves the first try's result bundle to `result.first-try.xcresult` (a number follows when that name is taken), since xcodebuild refuses a `-resultBundlePath` that is already there; the retry writes `result.xcresult`, which the workflow uploads.
- The iPhone build reads the Swift frontend's `<unknown>:0: error:` lines as errors, so a stale module that fails that way is counted as the stale cache's only error.
- The iPhone build omits a `fatal error:` after a path, line and column only if `cache_failure` recognizes the message, such as `module file ... not found` or `module file ... is out of date and needs to be rebuilt`.
  A missing header on another line still counts against its file.

A script that puts its own folder on `sys.path` sets `sys.dont_write_bytecode = True` first, or importing a sibling leaves a `__pycache__` folder in the repository.
`Scripts/agents/tests/test_bytecode_policy.py` fails for any script under `Scripts/` outside a `tests` folder that does not.

### The iPhone app's size
<!-- id: iphone-app-size; keys: ios-size, app-size.py, ios_size, size per module, IPA, App Store download, device build, TL44; src: Scripts/ios/app-size.py, Scripts/size_settings.py, Scripts/agents/run-ios-build.py, Scripts/agents/build-train.py, Scripts/agents/run_suite.py, Scripts/agents/merge_ios_shards.py, Makefile, Scripts/check.sh -->

The user's limits are the same for both apps: 30 MB, and 40 MB a strict one (see [Building TextMouth](building.md)).

- **On the Mac,** `make ios-size` builds the target TextMouthiOS unsigned in Release for the iphoneos SDK, under the heavy-work lock, and measures it with `Scripts/ios/app-size.py` (`IOS_SIZE_ARGS` passes options, such as `--json`).
  It builds the target with `-sdk iphoneos` and not a scheme with a destination, since a Mac with Xcode's SDKs alone has no iOS platform.
  The report gives the app (the files' sizes, counted as `make check` counts the Mac app's), the IPA, an estimate of the App Store download, the 15 biggest files, and the executable by module, from the linker's map.
  A Swift symbol counts for the module its mangled name begins with, any other symbol for the library it was linked from, and a last line holds the bytes in no symbol (headers, link-edit data, padding), so the lines add up to the executable's size.
  Zero-fill symbols (`__bss`, `__common`, `__thread_bss`) take memory but no bytes in the file, so they have a line of their own, outside the split.
  Under full LTO the map lists each symbol under the bitcode object that defined its name, and what the optimizer made with no such name under its own object, which the report counts as module unknown.
  The app is stripped as an archive strips it, since that is what ships; a plain build is about twice as large, with 14 MB of symbols.
  `app-size.py build --check` exits 3 above the strict limit.
- **On GitHub,** a request with `ios_size` gives the run its size job ([How a run goes](testing-github.md#how-a-run-goes)), where `run-ios-build.py --size-only` builds the device app alone, with 35 minutes, and writes `Size:` and `Size detail:` lines.
  The join adds them to `ios-summary.txt`, which the train's summary, each agent's result, and the suite's output print.
  `build-train.py request --ios-size` sets it, and so does `run_suite.py --remote` without `--no-ios-size`.
  The device build took 12 to 18 minutes; the iPhone jobs build for the Simulator only (`--no-size`).
  A device build that fails or runs late says `Size: not measured` and changes nothing else.
  Its executable, link map, and whole log go to the run's artifact `size-files`, kept three days ([The Mac app's size on GitHub](building-release.md#the-mac-apps-size-on-github)).
  It checks the toolchain stamp as the Simulator build does, and any failure but the time limit runs once more from an empty device folder, on a runner only, since emptying the module caches alone left the build database claiming modules that were gone.
- The device build takes `-Osize` and the settings of `Scripts/size_settings.py`'s profile `auto` (see [The Release size settings](building-release.md#the-release-size-settings)): `app-size.py` passes `size_settings.settings()` to `xcodebuild`.
  That is every setting on GitHub Actions, where the trains measure the iPhone app, and the light ones on a Mac.
  A Simulator build, and the tests, do not.
  `make ios-size` measures the result.
- `make check` builds the iPhone app for a device too and holds it to 30 MB (a warning) and 40 MB (a failure), even under `--without-tests` (see [Building TextMouth](building.md)).
  `app-size.py` reads the limits from `Scripts/check.sh`, and its default derived-data folder, `build/ios-size-DerivedData`, is absolute.
  Only a GitHub runner skips the step, with a line saying so.

## Installing on your own iPhone
<!-- id: installing-on-own-iphone; keys: make install-ios, install-on-device.py, devicectl, Developer Mode, free team, Apple ID, TEAM, DEVICE; src: Scripts/ios/install-on-device.py, Scripts/ios/iphone_release.py, Makefile, Scripts/agents/tests/test_install_on_device.py, project.yml -->

`make install-ios` builds the iPhone app, signed for your own team, and installs it on your own iPhone with no Xcode window.
No agent runs it, since it signs and installs, and installing is the user's.

Once, before the first run:
1. Add your Apple ID to Xcode: Xcode > Settings > Accounts, the plus button, Apple ID.
   A free Apple ID gives a personal team, and the app needs nothing a paid membership adds (it has no entitlements, and its bundle identifier is one a free team can register).
2. Download the iOS platform: Xcode > Settings > Components.
3. Connect the iPhone by USB, unlock it, and tap Trust.
4. Turn on Developer Mode on the iPhone: Settings > Privacy & Security > Developer Mode.
   The switch appears once the iPhone has been connected to Xcode, and the iPhone restarts when you turn it on.

Then run `make install-ios`.
It takes the heavy-work lock, so it waits behind any build already going on this Mac and says so, then:
- picks the team and the iPhone, and says which;
- builds with `xcodebuild`, which makes or updates the provisioning profile and registers the iPhone itself (`-allowProvisioningUpdates` and `-allowProvisioningDeviceRegistration`);
- installs with `xcrun devicectl device install app`, and tells you to open TextMouth on your iPhone.

Its variables:
- `SIZE_PROFILE=light` is the default, since the full profile's link takes several GB of memory; the light app is 25.7 MB, and its compiler takes much memory too ([The light build](building-release.md#the-light-build)).
  `SIZE_PROFILE=full` takes every size setting, and says to quit other heavy apps first (see [The Release size settings](building-release.md#the-release-size-settings)).
- `TEAM=<10-character team identifier>`, else the environment variable `TEXTMOUTH_TEAM`, else the one team in Xcode's preferences.
  With several teams the command lists their names and asks for `TEAM=`.
- `DEVICE=<name or UDID>`, else the one paired iPhone or iPad that `xcrun devicectl list devices` shows.
  With several, the command lists their names and asks for `DEVICE=`.
  Xcode 27's devicectl lists simulators too (reality "simulated"), which are skipped; a name matches in any case, with a curly or a straight apostrophe.
- `LAUNCH=1` starts the app on the iPhone after installing it.
- `device=`, `team=`, and `launch=` in lower case work as well; a value given as `DEVICE`, in the environment, or on the command line wins.

### Checking it, and when it fails
<!-- id: installing-on-own-iphone-fixes; keys: dry-run, install.log, exit status 2, expired profile, untrusted developer, VPN & Device Management; src: Scripts/ios/install-on-device.py, Scripts/agents/tests/test_install_on_device.py -->

`python3 -I -B Scripts/ios/install-on-device.py --dry-run` prints each command and runs none; it reads no preferences and lists no device, so a team or device not given shows as a placeholder.
The build's output goes to `build/ios-device/install.log`, and the tool prints only errors, a line each minute, and the verdict.
Exit status 2 means a missing step, with the words to fix it.
Any other failure exits with the failed tool's status and the log's path.

With a free team the profile lasts a week, after which the app stops opening: run `make install-ios` again.
The command prints the fixes for the errors a person is likely to meet:
- **Untrusted developer:** on the iPhone, Settings > General > VPN & Device Management, choose the developer, tap Trust.
- **Developer Mode off:** turn it on as in step 4, then run again.
- **Expired profile:** run again, which makes a new one.
- **Bundle identifier another team holds:** use the team that holds it (`TEAM=`), or sign the other Apple ID out of Xcode's Accounts.
- **No team:** step 1.
  If Xcode remembers a team but is signed out of every Apple ID, the command stops before the build and says to sign in again.
  If Xcode's preferences hold an Apple ID but no team, a sign-in was begun and not finished: the message says to sign in again in Xcode > Settings > Accounts, or to give `TEAM=`.
- **iPhone newer than this Xcode supports:** update Xcode.

## Building TextMouthiOS for the simulator
<!-- id: building-textmouthios-simulator; keys: xcodebuild, simctl, iPhone 17, DerivedData-ios.noindex, xcresult; src: project.yml, TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme, Scripts/agents/run_locked.py, Scripts/agents/run-ios-ui-tests.py, TextMouth/Phone/PhoneLaunchRequest.swift -->

The simulator needs the iOS platform and the iPhone 17 simulator runtime that Xcode 27.2 installs.
This is how the iPhone team builds and runs the app there.

### The scheme, the build folder, and the device
<!-- id: scheme-build-folder-device; keys: TextMouthiOS.xcscheme, derivedDataPath, DerivedData-ios.noindex, Spotlight, iPhone 17 simulator; src: project.yml, TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme -->

- **The scheme.**
  - `TextMouthiOS` is committed at `TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme`.
    XcodeGen writes it from the `scheme:` block of the `TextMouthiOS` target in project.yml.
  - It runs both iOS test bundles, `TextMouthiOSTests` and `TextMouthiOSUITests` (see [Testing the iPhone app](testing-iphone.md)), and gathers no code coverage.
  - The scheme Xcode made by itself held only the UI tests, which is why this one is committed.
- **One build folder.**
  - Every simulator build puts its products in `build/DerivedData-ios.noindex`, with `-derivedDataPath build/DerivedData-ios.noindex`.
    The folder is in `build/`, which git ignores.
  - The name ends in `.noindex` so that Spotlight does not index it.
  - It was 792 MB after the first build and run.
  - It is not the Mac's `build/DerivedData`.
    The two never share a folder.
- **iPhone 17 only.**
  - Every run uses the iPhone 17 simulator, as in `-destination 'platform=iOS Simulator,name=iPhone 17'`.
    Make no new simulator devices.
  - The first boot of a device adds about 2.1 GB of disk.
    The iPhone 17's data is 2.5 GB in all.
  - The disk is tight, so these two costs count against the free space before a run.

### Running under the lock, and no clean builds
<!-- id: running-under-lock-no-clean; keys: run_locked.py, run_suite.py --remote, exit status 3, xcodebuild clean, TestBuild, heavy-work lock; src: Scripts/agents/run_locked.py, Scripts/agents/heavy_lock.py, Scripts/agents/run_suite.py, Scripts/agents/github_run.py -->

- **The heavy-work lock.**
  - Every simulator build or test run goes through `Scripts/agents/run_locked.py`.
    It takes the heavy-work lock (see The heavy-work lock, above), runs one command, and exits with the command's status: `python3 -I Scripts/agents/run_locked.py NAME COMMAND...`.
    NAME says who holds the lock.
  - It waits up to three hours for the lock, and exits with status 3 if it never gets it.
  - Run it with `python3 -I`, which leaves its folder out of the import path.
    It finds `heavy_lock.py` beside itself, so it works from any checkout or worktree, and every one shares the one lock in the main checkout.
  - `Scripts/agents/run_suite.py NAME LOG` does the same for the full hosted suite (`xcodebuild test` on the macOS destination), writing the log to LOG.
    It ends an xcodebuild that stays silent for three minutes after its last test, prints the log's Executed line, and exits 0 only when the log says every test passed.
    Run it from the checkout to test, as a background task.
  - `Scripts/agents/run_suite.py --remote COMMIT NAME LOG` runs that suite on GitHub's macOS runners instead (see Builds on GitHub Actions, above).
    It takes no heavy-work lock, since it loads this Mac with a push only.
    It writes the run's log to LOG and judges it the same way; status 4 means the push or the run failed, which says nothing about the tests.
    It also prints what the run's iPhone build made: its verdict, its error count, and the files the errors are in with how many each holds (the details are in `ios-errors.txt` in the folder `LOG.remote-N`); that never changes the exit status.
    It waits its turn twice: for a train of this Mac's to end (the train's lock), and then, in `github_run.py`, for any run still on `TestBuild`.
  - Never wrap `make typecheck-ios`, `make typecheck-mac`, or `make typecheck-tests` in it.
    They take the same lock themselves, and would wait on their own parent.
- **No clean builds.**
  - Never run `xcodebuild clean`, and never delete the build folder.
    The build is incremental, and a clean one compiles every file again, under the lock, on a Mac with 8 GB of memory.
  - Nobody deletes anything during an agent run, so the next build overwrites a stale build and does not clear it.

### A build and a test pass
<!-- id: build-test-pass; keys: build-for-testing, test-without-building, resultBundlePath, xcresult, parallel-testing-enabled; src: Scripts/agents/run_locked.py, Scripts/agents/run-ios-build.py, Scripts/agents/run-ios-ui-tests.py -->

- **A build.**
  - `build-for-testing` compiles the app and both test bundles without running them.
    Its command has this shape, run under `run_locked.py`: `xcodebuild build-for-testing -project TextMouth.xcodeproj -scheme TextMouthiOS -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData-ios.noindex`.
  - The repository does not record the command line the iPhone team used, so check this shape against `xcodebuild -help` before relying on it.
- **A test pass and its result bundle.**
  - A pass of the iPhone team's last round ran `xcodebuild test-without-building` after a `build-for-testing`, with the `TextMouthiOS` scheme, the one build folder, `-parallel-testing-enabled NO`, and `-resultBundlePath` naming a `.xcresult` bundle for the pass.
    The destination was the iPhone 17 simulator, named by its id.
  - **Give each pass a new result-bundle name** (`pass4.xcresult`, then `pass5.xcresult`).
    The round's report says `xcodebuild` wants a new name for each pass, and nobody deletes anything during a run, so an old bundle stays where it is.
    The exact message of a repeated name was not recorded.
  - The bundle holds each test's results, the screenshots, and the notes the audits keep (see [The audit and its accepted findings](testing-iphone-audit.md)).

### Installing, launching, and the launch variables
<!-- id: installing-launching-launch-variables; keys: simctl install, simctl launch, SIMCTL_CHILD_, TEXTMOUTH_UI_TEST, TEXTMOUTH_OPEN_AT_LAUNCH, screenshot; src: TextMouth/Phone/PhoneLaunchRequest.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, project.yml -->

- **Installing and launching.**
  - The app's bundle identifier is `com.textmouth.TextMouth.iOS`, and the product is TextMouth.app.
  - `xcrun simctl install` puts the built app on the booted device, and `xcrun simctl launch` starts it.
    `xcrun simctl io booted screenshot FILE` takes a screenshot, and the app's log is the other way to see what it did.
  - Afterward run `xcrun simctl shutdown all`, since the Mac has 8 GB of memory.
- **The `SIMCTL_CHILD_` launch variables.**
  - `xcrun simctl launch` passes an environment variable to the app when its name starts with `SIMCTL_CHILD_`, and drops that prefix.
  - [PhoneLaunchRequest](../architecture/platforms.md#phonelaunchrequest) reads these variables in a Debug build, and the sandbox and open requests below.
    - `TEXTMOUTH_EXPORT_TO` gives Export an absolute folder path instead of a picker.
    - `TEXTMOUTH_UI_FEED_EPISODE` supplies an absolute audio file path for the test feed.
    - In the sandbox, `TEXTMOUTH_UI_SPEECH_MODEL=missing` simulates a model awaiting download.
    - `TEXTMOUTH_UI_TEXT_DRAFT` supplies nonempty text for a sandbox draft.
    - `TEXTMOUTH_UI_DAMAGED_INDEX=1` gives the sandbox an unreadable index before library startup.
    - In the sandbox, `TEXTMOUTH_UI_KEYBOARD=1` takes a hardware keyboard to be connected, so menus name their keys; any other sandboxed launch has none.
    - In the sandbox, `TEXTMOUTH_UI_HELD_SEARCH=1` lets each search of Search Library go on until it is stopped.
    - In the sandbox, `TEXTMOUTH_UI_INBOX` names the folder that stands for the app's Inbox, whose files TextMouth removes once the library has them.
    - In the sandbox, `TEXTMOUTH_UI_LARGE_ARCHIVE` gives a file name, and the question about a large archive asks about it, with no archive opened.
    - In the sandbox, `TEXTMOUTH_UI_CONVERSION` gives a book's title, and the Library shows that book's audio being converted, with nothing converted.
    - In the sandbox, `TEXTMOUTH_UI_SCAN` gives the text that each page of a scanned PDF is read as, with no text recognition.
      The book counts as one that an older TextMouth read, and read again its pages have only the first word.
    - In the simulator's test sandbox, `TEXTMOUTH_UI_KEYS` names an empty temporary folder by its absolute path; each key going down leaves a file there that says whether it counted as free, and what each screen that takes shortcuts answered before and after.
    - In the simulator's test sandbox, `TEXTMOUTH_UI_LOG` names an empty temporary folder by its absolute path, which gets a file for each line of the app's log, the seconds since 1970 in front.
      With `TEXTMOUTH_TRACE_LOG=1` the trace lines come too.
    - In the simulator's test sandbox, `TEXTMOUTH_UI_SHEET_ESCAPES` names an empty temporary folder by its absolute path.
      The three-sheet test counts one file for each Escape action.
      Each file says which route answered, `window` or `application`.
      It adds `after shortcut release` if UIKit still reported the opening shortcut's modifiers on Escape.
  - The placement probe's variable, `TEXTMOUTH_PROBE_SYSTEM_PLACEMENT`, is gone, with the probe test.
    Setting it now does nothing.
  - `SIMCTL_CHILD_TEXTMOUTH_UI_TEST=1` gives the launch a library of its own, in a sandbox.
    Without it, a run uses the simulator app's real container.
  - `SIMCTL_CHILD_TEXTMOUTH_OPEN_AT_LAUNCH=/absolute/path/to/book.epub` sends the app that file at launch, as another app would.
    The path must be absolute.
    The app copies the file and never moves or deletes the original.
  - Use a public-domain book from `TestData`, such as `TestData/alice.epub` (Project Gutenberg #11).

### Play, typing, and sound
<!-- id: play-typing-sound; keys: TEXTMOUTH_UI_SOUND, no sound tests, simulator audio, GITHUB_ACTIONS, speakers; src: Scripts/agents/run-ios-ui-tests.py -->

- **Do not press Play or type by hand, and run no sound test here.**
  The simulator plays through the Mac's speakers, which the user could hear at any hour, and the keyboard's clicks are sounds too.
  The interface tests that press Play or type run on GitHub's runners, where nobody listens, and so do the unit tests, which make no sound and so never skip.
  On this Mac the interface tests that make sound skip unless `TEXTMOUTH_UI_SOUND` is 1, and only `Scripts/agents/run-ios-ui-tests.py` sets it, which refuses to run anywhere but on a GitHub runner (see [Testing the iPhone app](testing-iphone.md)).
  Nothing records audio anywhere.
  The VoiceOver tests turn VoiceOver on, which would take over the user's own, so they run only in a request sent by hand on GitHub ([VoiceOver tests on GitHub](testing-voiceover.md)).
