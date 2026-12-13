---
id: FMT55
title: The iPhone converts the audio the Mac converts with Apple's converter (Ogg, Opus, AC-3, AMR, MP2, CAF, and the rest)
kind: format
status: done
priority: P2
platform: iphone
assignee: fmt55check
created: 2026-11-17
updated: 2026-12-13
found-by: phoneffmpeg
branch: feature/fmt55-iphone-convert-check
merged: 6b0ddba75
reason:
related: FMT54
docs:
labels:
---

## Description

**What's missing.** Since FMT54, the iPhone converts the formats only FFmpeg reads, as the Mac does. It still refuses the audio the Mac converts with Apple's converter, afconvert: Ogg, Opus, AC-3, AMR, MP2, CAF, and the rest of `ImportAudioConverter.convertedExtensions`. The iPhone has no helper programs, so it says "Add it on your Mac, then send the book here." (`PhoneImportRefusal.convertedAudio`).

**The goal.** Parity: the user wants the iPhone at or near the Mac's features (November 16, 2026).

**Ways to do it.**
- **The in-app FFmpeg.** Its build already has the Ogg demuxer and the Vorbis, Opus, FLAC, and AC-3 decoders: an Ogg Vorbis file named .mka converts today.
- **AudioToolbox.** iOS has Apple's own converter API, which afconvert itself uses on the Mac.

Choose per format, and say why.

**Limits.**
- Measure the iPhone app's size before and after (`make ios-size`). The limit is 30 MB, and 40 MB strict; it is 16.1 MB with FMT54.
- Each format must import to the same book as on the Mac.

**From** phoneffmpeg's question 4 (November 17, 2026). The review judged that answer sound and asked for the size to be measured first.

## Comments

### 2026-12-12, fmt55, 28 lines

Built by fmt55 on `feature/fmt55-iphone-convert`; the train has not run yet, so nothing below is tested on an iPhone simulator.

**The converter for each format: the app's own FFmpeg for all of them, AudioToolbox for none.**
- Ogg holding Vorbis, Opus, or FLAC (.ogg, .oga, .opus): FFmpeg, whose build already held the Ogg demuxer and the three decoders. The hard rule decides it: none of these may reach Apple's decoders.
- AC-3 and Enhanced AC-3 (.ac3, .ec3, .eac3): FFmpeg; the decoders were there, and the two raw demuxers are added. The stream identifier tells the two apart.
- MP1 and MP2 (.mp1, .mp2, .mpa): FFmpeg; MP2's decoder was there, MP1's and the MPEG audio demuxer are added.
- AMR, narrowband and wideband (.amr, .awb): FFmpeg; the demuxer, parser, and both decoders are added.
- 3GPP (.3gp, .3g2, .3ga): FFmpeg; the MPEG-4 demuxer is added, and AAC's decoder was there.
- AU (.au, .snd), AIFF-C (.aifc), CAF (.caf), Wave64 (.w64): FFmpeg; each one's demuxer is added, with QuickTime's IMA ADPCM and iLBC for AIFF-C and CAF. Their PCM, Apple Lossless, A-law, and mu-law decoders were there.
- Why not AudioToolbox, even for the containers that hold plain PCM: a CAF can hold Opus, so no container could be handed to AudioToolbox whole without breaking the hard rule; an AudioToolbox call inside the app cannot be stopped once it spins (the reason the Mac keeps afconvert in a child process), while FFmpeg's session asks its stop check before every read and runs under the engine's time limits and memory floor; and FFmpeg already feeds the one writer every conversion shares. What FFmpeg in the app risks is its own: a decoder's crash ends the app, as for FMT54's formats.

**The Mac's afconvert arguments, and the iPhone's settings.**
- The Mac: `afconvert -f m4af -d aac[@rate] -b <bit rate>` for a lossy source, `-f m4af -d alac/<1, 3, or 4>` for a lossless one, after `-f caff -d LEI<bits>@<rate> -c 2 --mix` for more than two channels.
- The iPhone: the same target from the same function (`ImportAudioConverter.target`): AAC-LC or Apple Lossless in .m4a, the same channels (two at most), sample rate, bit depth, and bit rate, the bit rate from the file's bytes over its length as on the Mac. The .m4a carries no tags, as afconvert's carries none (measured on December 12, 2026, macOS 27.2). The chapters are the Mac's: an Ogg file's CHAPTER comments, a CAF's markers, an AIFF-C's markers.
- What differs: the encoder's front is AVAssetWriter, not afconvert; more than two channels are mixed by TextMouth's own mix, not Apple's `--mix`, and a file that does not say which channel is which is mixed as FFmpeg's default layout where the Mac refuses it; Opus in a CAF is written at 48,000 Hz where the Mac writes the CAF's stated rate (24,000 Hz in the sample); a raw AC-3, MPEG audio, or AMR stream states no length, so FFmpeg estimates it, the .m4a is measured after the decode, and the AAC bit rate can be one standard step from the Mac's.

**The refusals.** `PhoneImportRefusal.convertedAudio` is gone, with its line and its 24 translations. A file of no audio is "The audio file NAME could not be read for converting.", as on the Mac. One refusal is left, `undecodedSound`: a file of one of these containers whose codec FFmpeg does not decode and Apple's converter does (CAF's "apac" and "dvi8"), told as "TextMouth can't convert the sound of “NAME”: it is in a kind of audio it does not read. Add it on your Mac, then send the book here." No new line was needed.

**The size.** Each addition's cost to a stripped iphoneos program that links the session, from the linker's maps of two local builds (December 12, 2026): 249,328 bytes in all (1,823,664 to 2,072,992).
- The MPEG-4 demuxer and what it pulls in (for 3GPP): about 143 KB.
- The AMR narrowband decoder 33 KB, the wideband 32 KB.
- iLBC 12 KB; WAVE and Wave64 9 KB; CAF 5 KB; MPEG audio 4 KB; AIFF 4 KB; FLAC 3 KB; AU 2 KB; ADTS AAC 1 KB; AC-3 and Enhanced AC-3 2 KB; the AMR demuxer and parser 2 KB; QuickTime IMA ADPCM and MP1 under 1 KB.
- The Mac's helper is not changed: the additions are built for the iPhone and its simulator alone.
- The whole app's size before and after is the train's to measure (`--ios-size`); it was 20,636,841 bytes on train 1212-1458.

**Not built, and why.**
- An MPEG-4 or QuickTime file under a played extension (.m4a, .mp4, .mov) whose codec the Mac converts, such as AC-3 or Opus: on the Mac afinfo says what it holds, and the iPhone has no afinfo, so it is left as it is. Asking FFmpeg instead would put every .m4a and .m4b import through its probe, which wants its own review. Opus in an .mp4 therefore still reaches the iPhone's own player: a finding for the orchestrator.
- A cue sheet over one of these files is not measured before its conversion on the iPhone, but for Ogg.

### 2026-12-12, fmt55check, 19 lines

Checked by fmt55check on `feature/fmt55-iphone-convert-check`, from fmt55's 283daba61; READY at f98211e9e (main 0.6.8 merged).

**Fixed, each with a test that failed without it.**
- An HE-AAC (or HE-AAC v2) CAF failed its length check on the iPhone: FFmpeg 9.0.2 states half its length (1.5 seconds of 3, measured with the iPhone's FFmpeg built for the Mac), and the .m4a was held to that. Afconvert's recipe now takes a CAF's length from its own chunks (`Recipe.statedLength(of:as:reported:)`, CAFMarkerReader), afinfo's length on the Mac. Commits 58f6c9549, 3830f870b; tests `AppleConvertedContainerTests.testACAFStatesTheLengthOfItsOwnChunks`, `AppleConvertedInAppTests.testARawStreamIsMeasuredAndAStatedLengthIsHeldTo`.
- An IMA4 or iLBC CAF as afconvert writes it was refused on the iPhone as "TextMouth can't read “NAME” as CAF. It may be damaged, or named for another format.": FFmpeg 9.0.2's CAF demuxer refuses its packet table (0 packets, with remainder frames; FFmpeg 7.1.1 read it). The iPhone now reads such a file through a hidden clone beside it whose table states the data's packet count (`FFmpegAudioConverter.readableCopy(of:as:)`, `CAFMarkerReader.Contents.unstatedPacketCount`, suffix `.audio-readable.caf`, removed after and by the leftover sweep); the copy reads as 3.000000 seconds, afinfo's length. New samples `caf/tones-ima4.caf` and `caf/tones-ilbc.caf`. Commits 7661af3b7, 861742a09; tests `CAFMarkerReaderTests.testAPacketCountTheTableLeavesOutIsTheDataChunks`, `AppleConvertedContainerTests.testACAFWhoseTableStatesNoPacketsIsReadThroughACopy` and `testACopyThatCannotBeWrittenRefusesTheFile`, and both samples in `AppleConvertedImportTests`' table.
- build.py's comment said iLBC served AIFF-C: FFmpeg's AIFF demuxer refuses an iLBC AIFF-C file (1acf1d55b, a comment; the build key is unchanged).
- Lean: one helper builds the three hidden names beside a source (6e376ca29); AUDIO_READABLE_COPY_FAILED joins LogContentPolicyTests' tags (4440fa3e4).

**Trains.**
- fmt55's, 1212-1826 at 283daba6: Mac passed; the iPhone's one failure was DR01's `LibrarySearchUITests`, a file only its branch has. iPhone app 21,004,029 bytes.
- Mine, 1212-1941 at f98211e9e: every FMT55 class passed on the Mac and the iPhone, the damaged copies of the two new samples included. The failures were FR53 F2/F3's, a branch in the same train (`IOSBranchTests`: FeedNetwork+App.swift names PhoneDefaults; `PhoneSpeechModelDownloadTests.testTheSectionComesAfterPictures`). xcodebuild stopped iPhone job 3 before its unit tests ran ("Invalid parameter not satisfying: devicePair"); 73 of those 74 classes are on this branch, and all 73 passed in fmt55's train (the 74th is FR53's). iPhone app 21,093,664 bytes; libFFmpegSession.a in the executable grew from 1,708,109 to 1,963,700 bytes.
- `IOSInfoPlistTests.testTheAudioTheMacHandsToAfconvertIsOfferedAsOnTheMac` passed on the iPhone simulator, so iOS 27.2 declares `org.xiph.ogg-audio` and the other system types.

**Left, my judgement.**
- An iLBC AIFF-C file is refused on the iPhone with the damaged-file words, where the Mac converts it; `undecodedSound` would be the right refusal. Rare.
- Mono HE-AAC (in CAF or 3GPP) becomes a stereo .m4a on the iPhone: FFmpeg's AAC decoder gives two channels; the Mac's is mono.
- A file of more than two channels that names no layout is mixed on the iPhone as FFmpeg's default layout, where the Mac refuses it, as fmt55 wrote; AIFF's own order for six channels differs from that default.
- Lean: AIFFMarkerReader repeats CAFMarkerReader's bounded chunk walk (about 30 lines); a CAF conversion on the iPhone walks the CAF's chunks three times, a few small reads each.
- Docs for the documentation pass: `docs/user/import-progress-and-errors.md` line 130 (a CAF on the iPhone "isn't available on iPhone yet"), `docs/user/formats-list.md` line 211, `docs/developer/testing-formats.md` line 253, and this issue's "with QuickTime's IMA ADPCM and iLBC for AIFF-C and CAF" (IMA4 for both; iLBC for CAF alone).

### 2026-12-13, orchestrator, 1 line

Closed as done: merged in 6b0ddba75.

### 2026-12-13, orchestrator, 1 line

Merged 6b0ddba75, after train 1213-0410 tested it merged after B63 and before DR01 on main. FU58 must be settled, or its reasons stated, before FMT55 goes in a changelog (the user parity rule). The orchestrator corrected three stale docs lines on the branch before its train (ed99f2fb9, a33abed69, 1150d88dd). This description still says iLBC serves AIFF-C; it serves CAF only (1acf1d55b).
