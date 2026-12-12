# fmt55check (Opus): check FMT55, take over its train, and fix what fails

Slug: `fmt55check`. Issue: FMT55 (P2, iPhone).
**Your branch:** `git switch -c feature/fmt55-iphone-convert-check 283daba61` (fmt55's tip of `feature/fmt55-iphone-convert`, with main 893a4b63b merged).
Merge main into your branch with `--no-ff` before your own train. FMT55 merges after 0.6.8, which goes out tonight.

## Why

fmt55, a Fable builder, made the iPhone import the audio the Mac converts with afconvert. The formats are Ogg (Vorbis, Opus, FLAC), AC-3 and E-AC-3, MP1 and MP2, AMR, 3GPP, AU, AIFF-C, CAF and Wave64, and all of them go through the app's own FFmpeg. Its report is `build/orchestrator/dec11/fmt55-report.md` in the main checkout: read it first, including its handoff note.
- **Built and type-checked, but no test has run yet.** Its train request (`fmt55`, at 283daba6, areas import, phone, audio and ogg, with `--ios-size`) rides the train after FU54's merge gate. That train starts about 18:45 and reports about 20:15 (my estimates), in `build/orchestrator/train/results/fmt55.md`.
- **The user's rule.** The iPhone matches the Mac, and the iPhone app stays under 30 MB (40 strict). It is 20.6 MB today, and fmt55 measured 249,328 bytes added.

## Your task

1. **Review FMT55 as a checker while its train runs**, and fix what you find, each fix with a test that fails without it:
   - **The FFmpeg build** (`Scripts/vendor/ffmpeg/build.py`). Only the iPhone's and the simulator's libraries change, and every added demuxer, decoder and parser is needed.
   - **The import's route.** Nothing of these formats reaches Apple's decoders on the iPhone: no Ogg, Vorbis or Opus, ever.
   - **The same book as on the Mac.** fmt55 lists where its file differs from afconvert's: AVAssetWriter's encoding, the surround mix, Opus in CAF at 48 kHz, raw streams' estimated lengths. Judge each one.
   - **Damaged files, Cancel, a stuck call, and memory.** A crash or hang in FFmpeg ends the iPhone app.
   - **The one refusal left** (`undecodedSound`) and its words.
   - **The iPhone's document types**, which now include Ogg Audio and ALAC Audio.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **fmt55's train.** When its result comes, fix every failure on your branch. Read the "iPhone tests on GitHub" line and the size. fmt55 names the risky tests in its note.
3. **Your own train:** `python3 -I Scripts/agents/build-train.py request --agent fmt55check --branch feature/fmt55-iphone-convert-check --areas import,phone,audio,ogg --classes <fmt55's classes and yours> --ios-size --note "FMT55 check"`. Wait for it with `Scripts/agents/wait_train.py`, fix, and report its exact Executed lines.
4. **Not yours:** B66, an .m4a, .mp4 or .mov whose track is Opus or AC-3, which the iPhone imports as it is. fmt55 found it, and it is filed. Name it if your review touches it.

## Rules for this branch

- Never read FFmpeg's sources: they are LGPL. Work from its documentation, its configure options, and our `Scripts/vendor/ffmpeg` files only.
- Never play, probe or decode Ogg through Apple's frameworks, on either app.
- A local FFmpeg build only if you must: through `Scripts/vendor/ffmpeg/build.py`, under the Mac's heavy lock (`python3 -I Scripts/agents/run_locked.py fmt55check-ffmpeg <command>`). Never with LTO.
- Tonight from about 22:45, `make check` runs on this Mac for the release. Your type-checks then wait for the heavy lock: keep reading and writing meanwhile.
- No test plays sound on this Mac, and the hosted suite never runs here.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-docs` and `make lint-ogg`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fmt55.md`, fmt55's own brief.
- `Issues/FMT55.md`.
- The parity audit's gaps 1 and 2 (`research/IPHONE-PARITY-2026-12-11.md`).

## Report

At most 30 lines:
- READY or not, at a named tip;
- each finding, with its severity, its fix commit, and the test that proves it;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
