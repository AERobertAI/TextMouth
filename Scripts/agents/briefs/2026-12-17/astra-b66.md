# B66: the iPhone converts an MPEG-4 file's Opus or AC-3 track, as the Mac does (GPT-6.3 Astra)

Slug: `astra-b66`. Issue: B66 (`issuelib show B66`), assigned to you.
Branch: `fix/b66-iphone-mpeg4-codec-astra`, made for you from local `main`.

The Mac asks afinfo, in a watched child process (`AudioFileInfo`), what an .m4a, .mp4, .m4b or .mov file holds, and converts an Opus or AC-3 track to the book's AAC. The iPhone can run no afinfo, so it imports such a file as it is, and its player then decodes the Opus or AC-3 track with Apple's decoders in the app's process. The user's standing rule since a Mac freeze on October 14 (B06, B07): Apple's decoders and players never touch Ogg, Vorbis or Opus. FMT55 moved every format the Mac converts by its extension to the app's own FFmpeg on the iPhone; a codec inside an MPEG-4 file has no extension to see.

## Items (one commit each, with its tests)

1. **The iPhone asks the app's FFmpeg what an MPEG-4 file's audio track holds** (.m4a, .mp4, .m4b, .mov), reading the container only, never decoding, and converts an Opus or AC-3 track to AAC through the FFmpeg path FMT55's conversions use, so the book matches the Mac's. Every other track imports as today, byte for byte.
2. **Measure the probe's cost:** every .m4a and .m4b import pays it. Time it on the largest MPEG-4 fixture the tests have, or one a test makes, and give the numbers in your report.
3. **Tests**, each failing with its fix undone (say how you checked): an .m4a with an Opus track and one with an AC-3 track, made by the test with the app's FFmpeg, import on the iPhone's path as AAC; an AAC .m4a imports unchanged. Put them in the iPhone's unit bundle.

## Safety (the user's rules)

- No test may hand an Opus or AC-3 track to Apple's decoders or players on this Mac: AVAudioFile, an AVAsset's tracks, AVPlayer, ExtAudioFile, Audio Toolbox. A test that could must skip off GitHub's runners with `skipUnlessGitHubRunner` (`TextMouthProductionTests/HostedTestIsolationSupport.swift`).
- Nothing plays sound on this Mac; no crash or trap probes here.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B66 FMT55`; `doclib find "FFmpeg"`; `TextMouth/Parsers/AudioFormatExtensions+Sniffing.swift` (`isNeverDecodedInApp`), `AudioContentSniffer.swift`, `TextMouth/Services/FileImportService+AudioConversion.swift`, `ImportAudioConverter.swift`, FMT55's commits (`git log --oneline --grep FMT55`), and their tests.

## Builds tonight

The compile line on this Mac is long tonight. Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent astra-b66 --wait 40`, then the same with `--platform ios --tests`. If one gives up waiting for the lock, request the train anyway and say so. The next train is a merge gate that carries only the orchestrator's merge requests: your request is held and put back in order for the train after, so don't re-request.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas import,phone,audio,ogg --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines, with the probe's measured time, the documentation wording (edit no Markdown) and a changelog sentence for both apps.
