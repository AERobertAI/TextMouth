# fmt55 (Fable): the iPhone imports the audio the Mac converts with afconvert

Slug: `fmt55`. Issue: FMT55 (P2, iPhone), assigned to you on `feature/fmt55-iphone-convert`.
**Your branch:** `git switch -c feature/fmt55-iphone-convert feb2567da` (main on December 12, 2026 at 15:00).
Main gains FR78 phase 5, FU53 and FU54 tonight. Merge main into your branch with `--no-ff` before your train.

## Why

The user's rule since December 11: the iPhone matches the Mac, and a gap that is only not built yet holds a release. Tonight's parity audit, `research/IPHONE-PARITY-2026-12-11.md` gaps 1 and 2, puts this gap first after FMT63.
- The Mac converts Ogg, Opus and the formats in `AudioFormatExtensions.coreAudio` (AC-3 and E-AC-3, MP1 and MP2, AMR, 3GPP, AU, AIFF-C, CAF, Wave64) to .m4a at import, with afconvert, a separate program (`ImportAudioConverter`).
- The iPhone runs no program, so it refuses them all (`PhoneImportRefusal.convertedAudio`): "Add it on your Mac, then send the book here."
- Since FMT54 the iPhone already converts the formats only FFmpeg reads, with the app's own FFmpeg (`FFmpegAudioConverter`, `TextMouthFFmpeg/Session`).
- That FFmpeg build already holds the Ogg demuxer and the Vorbis, Opus, FLAC and AC-3 decoders.

## Your task

1. **Choose a converter for each format, and say why in the issue and the architecture doc.**
   - **The in-app FFmpeg.** Where its build has, or can cheaply add, the demuxer and decoder.
   - **AudioToolbox** (`ExtAudioFile` / `AVAudioConverter`), in process.
   - **Two hard rules:**
     - Ogg, Vorbis and Opus never reach Apple's decoders on either app: the user's Mac froze on October 14 when Apple's Vorbis decoder hung (`AudioFormatExtensions.isNeverDecodedInApp`, B06, B07).
     - The Mac keeps Apple's rarer decoders out of the app's process. On the iPhone, prefer FFmpeg for any coded format it decodes, and say what in-process AudioToolbox would risk wherever you use it.
2. **The same book as on the Mac.** Each format imports on the iPhone to the book the Mac makes from the same file: the same output format and settings as `ImportAudioConverter`'s .m4a, the same chapters (CAF's markers since DR29, now in main), and the same title and author.
   - Compare the Mac's afconvert arguments with your FFmpeg or AudioToolbox settings, and say what differs.
3. **The refusals go.** `PhoneImportRefusal.convertedAudio` refuses nothing the iPhone now converts, and any format left out keeps a refusal that names why, never "yet".
   - Cancel and the import's progress work as for FMT54's formats.
   - A damaged file is refused as on the Mac, never a trap.
4. **Size.** Measure the iPhone app before and after (`--ios-size` on your train; it is 20.6 MB today, with a 30 MB limit and 40 MB strict).
   - If you add FFmpeg decoders or demuxers, list each one with its cost (`Scripts/ffmpeg/`, and see how FMT54 configured the build).
5. **Tests in the iPhone unit bundle:**
   - a small file of each format, made in the test or kept as a fixture of a few kilobytes, converted to the book the Mac makes;
   - a damaged copy of each;
   - Cancel;
   - for each format, the refusal or the conversion.
   - No test plays sound.
   - On the Mac, Apple's decoders may run only where they already do (afconvert in its own process).
6. **Docs:** `docs/user/formats-list.md`, the import pages' iPhone lines, `docs/architecture/platforms.md` and the converter's architecture section. Run `doclib affected`. Translate any new interface line into all 24 languages.

## How a Fable agent works this week (the user's rule, November 28)

Build until the type-checks are clean, request one train, write a handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting.
- The note gives your branch and tip, the train request, what to watch in its result, and the known risks.
- A fresh Opus agent then waits for the train and fixes it, and a checker reviews after.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check.
- **Train:** `python3 -I Scripts/agents/build-train.py request --agent fmt55 --branch feature/fmt55-iphone-convert --areas import,phone,audio --classes <your classes> --ios-size --note "FMT55"`.
- Requests can be held while the orchestrator merges, and they leave after.
- Tonight from about 22:45, `make check` runs on this Mac for the release. Your type-checks then wait for the Mac's heavy-work lock: keep reading and writing meanwhile.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Issues/FMT55.md`.
- The parity audit's gaps 1 and 2.
- FMT54's history: `git log --grep FMT54`, and `docs/architecture` on the in-app FFmpeg.
- `docs/agents/writing-docs.md`.

## Report

At most 30 lines:
- the commits;
- each format, its converter, and why;
- the size before and after;
- the tests;
- the checks' results;
- the train request;
- the handoff note;
- anything left, with any decision of yours marked as yours.
