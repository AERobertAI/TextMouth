# Imports: audio only FFmpeg reads
<!-- id: imports-audio-ffmpeg; keys: FFmpeg, FMT50, TextMouthFFmpeg, WMA, Matroska, WebM, helper, sandbox; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The rest of the audio import is in [Imports: audio](imports-audio.md).

## Which files go to FFmpeg
<!-- id: audio-only-ffmpeg-reads; keys: FFmpegAudioConverter, FFmpegContainer, ASF, copy protection, FMT31, FMT50, extensions; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Models/FFmpegImportWording.swift -->

- Which files: FFmpegAudioConverter.converts(_:) is true for a file in either of two cases, whatever its name.
  - Its extension is in FFmpegAudioConverter.extensions (15 of them, joined to ImportAudioConverter.convertedExtensions so the reader guards keep them from Apple's decoders; "mpp" is not one, since Microsoft Project uses it).
  - Its bytes are of a container only ffmpeg reads, as FFmpegContainer.of(fileAt:) tells: ASF, Matroska, FLV, AVI, RealMedia, Musepack 7 and 8, or Speex in Ogg.
  Ogg of any other codec stays with afconvert, and a file of TextMouth's own readers (OwnAudioConverter.format(of:)) is never ffmpeg's.
  No failed Apple open ever chooses the path.
- Dispatch: ImportAudioConverter.convert returns FFmpegAudioConverter.convert first for such a file, before keepChapters, since FFmpegAudioConverter.convert keeps the chapters itself.
  FFmpegContainer reads only the first bytes (AudioContentSniffer.firstBytes).
  ASFHeader.isCopyProtected walks the ASF header for the four protection objects, PlayReady's among them: every object at least 24 bytes and inside its parent, at most 10,000 objects, at most 16 MB (maximumHeaderBytes), one nested level.
  A protected file is refused before the helper is started, or on the iPhone before any file is converted (`PhoneImportRefusal.refuseConversion`).
  Both apps refuse a Matroska or WebM file when every sound track names a nonzero encryption algorithm under ContentEncodingType 1 (`MatroskaHeader`, RFC 9559).
  Compression alone sets no encryption mark.
  When the track list follows the sound, `MatroskaHeader` looks it up in the [segment index](https://www.rfc-editor.org/rfc/rfc9559.html#section-6.1) or steps over clusters of known size.
  `RealMediaHeader` checks the MIME field of each [Media Properties header](https://multimedia.cx/rmff.htm) for [the encrypted RealAudio type](https://github.com/MediaArea/MediaInfoLib/blob/master/Source/MediaInfo/Multiple/File_Rm.cpp).
  A plain audio stream in the same file still goes to the converter.
  For a file with both, `FFmpegContainer.encryptedSound(fileAt:)` passes the marks to [the session](#the-helper-and-its-stream).
- For Musepack 8, the [stream header](https://mutagen-specs.readthedocs.io/en/latest/mpc/sv8.html#stream-header-packet) counts the samples in the final packet even when it is only partly filled.
  FFmpeg counted just the two full packets of a 4.5-second recording, giving 3.344 seconds.
  For conversion and cue sheets, TextMouth checks the header's CRC and takes the sample count less any samples to skip at the start.
  It skips optional packets by size to find the header, reading at most 36 bytes from each of up to 1,000 packets.
  The shared import test uses a tagged recording made with mpcenc.
- Tracks left out: FFmpegAudioConverter.tracksToLeaveOut(of:located:) names, among a book's several tracks, the files called like one only FFmpeg reads whose bytes are of no container it reads.
  It names every file only FFmpeg reads when the Mac app's helper is missing; the iPhone's session, in the app, never is.
  FileImportService.leavingOutWhatOnlyFFmpegReads removes their staged copies and returns the notice (FFmpegImportWording.tracksLeftOutNotice), and the book is refused only when no track is left.
  The original stays then, whatever the settings say (`ImportRun.lacksSound`, B165).
- The iPhone starts no program, so it runs the same session inside the app ([The in-app run](#the-in-app-run)), and its files are converted as the Mac's are; the build is in [Building TextMouth](../../developer/building.md).
  It converts with that session the audio the Mac hands to afconvert too ([below](#the-audio-the-mac-hands-to-afconvert)).

## How many bytes a film gives each sample
<!-- id: film-pcm-width; keys: B362, AVIHeader, A_MS/ACM, WAVEFORMATEXTENSIBLE, OpenDML, CodecPrivate, APFS; src: TextMouth/Parsers/AudioSampleForm.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouthFFmpeg/Session/session.c -->

Reading the top 24 bits of a four-byte sample as a three-byte sample gives noise a third too long.
Both apps use the stored width for integer PCM.

- In AVI, `AVIHeader` reads up to 10,000 chunk headers and the first 40 bytes of each sound format before the movie data or another RIFF segment.
  A recorder can leave the list sizes wrong, so the reader follows `hdrl`, `strl` and `strh`, requiring a complete PCM format in `strf` and a frame size that agrees with the stored width.
  The temporary copy sets the valid bits to the full width.
  When only some sound tracks need a copy, TextMouth probes the original first.
  It reuses that probe and reads the original if the chosen track needs no change and the readers agree on the counts of all streams and of sound tracks.
  Otherwise it probes the copy for its own depth and timing.
- In Matroska and WebM, FFmpeg restores the WAVE extension even from a compressed header.
  It reports the valid bits in place of the stored depth.
  Before FFmpeg times the first packet, `use_matroska_pcm_width` takes the width from the frame size and channel count, checking the PCM identifier, valid bits and any stated byte rate.
  This needs no copy and leaves the encryption check alone.

## Temporary copies for FFmpeg
<!-- id: ffmpeg-temporary-copies; keys: readableCopy, fclonefileat, O_EXCL, audio-readable.caf, freeSpaceReserve; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/ImportScratchSpace.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Base/FileStamp.swift, TextMouth/Parsers/FileDigest.swift -->

`FFmpegAudioConverter.readableCopy` puts a hidden file beside the source when FFmpeg needs a different header.
When the source is a symbolic link, TextMouth opens the file it points to.
For a change of a few bytes it first tries to clone the open file on a volume that supports it.
If the copy's name is taken, the conversion fails and leaves that entry alone.
If the clone fails, an AVI needs room for the whole film plus the 1 GB import reserve when free space is known.
The full copy checks for cancellation before each piece of at most 1 MiB.
Failure, cancellation and completion all remove the copy only if the name still has the same file identity.
After an interruption, `removeLeftovers` recognizes a readable copy by its hidden UUID name and `.audio-readable.caf` suffix.
It removes this device's own copies and those unchanged for more than a day (`ImportScratchSpace.isAbandoned`).

## The helper and its stream
<!-- id: ffmpeg-helper-and-stream; keys: TextMouthFFmpeg, FFmpegHelperStream, FFmpegReport, protocol, HEAD, INFO, PCM, END; src: TextMouthFFmpeg/main.c, TextMouthFFmpeg/Session/session.c, TextMouthFFmpeg/include/TextMouthFFmpegProtocol.h, TextMouth/Services/FFmpegHelperStream.swift, TextMouth/Services/FFmpegReport.swift -->

- The helper: FFmpeg 9.0.3 is built into TextMouthFFmpeg, a program in the app's Contents/MacOS (FFmpegAudioConverter.locateBundled finds it; none on iOS), and an ffmpeg installed on the Mac is never used for the import (the editor's filters still use one: FFmpeg.locate).
  One run is one file: "probe" says what the file holds, "decode" adds its sound as plain samples, each as a stream of records on the helper's standard output that TextMouthFFmpegProtocol.h defines (HEAD, INFO, TAG, STAG, CHAP, PCM, END).
  FFmpegHelperStream reads them against the protocol's limits, so a helper that writes nonsense costs a failed import: a record over its kind's size, out of order, an empty PCM record, samples that are not whole frames, or an END that counts other frames.
  The helper's optional last argument says of each sound track whether it is encrypted, as in "10" for an encrypted one and then a plain one.
  FFmpeg doesn't say which track a stream comes from, and makes no stream of a track that names no codec, so `choose_stream` matches the marks by order, and only when there is one for each stream of sound.
  In protocol 4, `INFO` gives the start of the chosen sound, the declared picture length, and the channels the file's header states (`stated_channels`).
  `INFO` gives `chapters` only past 4,096; `FFmpegReport.chaptersLeftOut` counts the rest.
  It also says when the file states no length and FFmpeg guesses it from the file's size (`length_guessed`), as for a recording that a crash cut off.
  Such a guess sets the conversion's limits, and the .m4a is measured instead of held to it (`FFmpegReport.guessesItsLength`).
  `END` gives the furthest packet times for sound and moving pictures and counts gaps filled between good frames.
  For a late Matroska track, `FFmpegReport` subtracts its start from the segment end, Lavf's end tag and chapter times.
  A track length that already measures the sound stays as given.
  The session asks for picture packets only when decoding ASF, FLV or a Matroska file with no sound track length.
  It uses only their timestamps.
  When the final picture has no packet duration, the interval from the preceding picture counts if it agrees with the frame rate.
  In MPEG-4, 3GP and AVI the demuxer can skip the picture data.
  When only the picture reaches the stated end of a film with no separate sound length, `FFmpegReport.lengthToCheck` holds the conversion to the span of the sound packets.
  Even a small difference between the declared sound and picture lengths means the sound has its own length to check.
  If both tracks stop early, the [usual length check](imports-audio.md#what-watches-a-conversion) still applies.
  The file is opened by the session itself (`tmff_open_regular_file`), a regular file only, and FFmpeg reads it through the session's own callbacks, with no FFmpeg protocol built and the demuxer named from FFmpegContainer.demuxer.
  A FIFO is never waited on, and a symbolic link is refused (`O_NOFOLLOW`); `runSession` resolves the path first, on both platforms, so a link to a good file still converts.

## Confining and watching the helper
<!-- id: ffmpeg-helper-confinement-watching; keys: sandbox, sandbox_init, exit status 12, watchdog, grace after END, output cap, AUDIO_DECODER_REFUSED; src: TextMouthFFmpeg/main.c, TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift -->

- Confinement: once the file is open, main.c calls sandbox_init with a profile written out as text, `(version 1)(deny default)` (flags 0), so the helper can compute, read that descriptor, and write its standard output, and no more.
  The built-in profile named "pure-computation" is not used: a process built with the macOS 27 SDK that asks for a built-in profile is killed by the kernel, and the 27.2 SDK's sandbox header dropped the constants.
  Apple marks the profile language private and flags 0 reserved, so a refusal exits the helper, and the tests that check its confinement fail, rather than letting it run unconfined.
  A refusal ends it with exit status 12 (TMFF_EXIT_NOT_CONFINED), which is FFmpegImportWording.notConfined; it reads nothing.
  The processor's features are asked first (tmff_session_prepare), since the sandbox blocks sysctl and FFmpeg found fewer afterwards.
  Every fatal signal ends the helper with _exit on a stack of its own (status 70, so no crash report), and SIGXCPU with 71.
  The session sets thread_count to 1 before the decoder opens, and av_max_alloc to 256 MB.
  The session's `frame_buffer` callback limits a decoded frame to 16,777,216 samples across all channels (`MAX_DECODED_SAMPLES`).
  A frame past it ends the decode with exit status 13 (TMFF_EXIT_FRAME_TOO_LARGE, `FFmpegImportWording.frameTooLarge`) before any allocation, and is never skipped as damaged; the iPhone has the same bound.
- Watching it: FFmpegAudioConverter.probe and decode run the helper under WatchedProcess.runStreaming, whose watchdog looks every 0.25 s.
  - The decode gets a minute plus a tenth of the length, 1 GB, and a stall of 60 s; the probe 30 s plus the size at 20 MB/s, 512 MB, and a stall as long as that.
  - The decode's output file is the .m4a the app writes, so the helper's pipe is never capped by the kernel: the reader checks the file's size against the cap before each block and once at the end (checkOutputCap, WroteTooMuch), and the watchdog looks too.
  - A reader that returns after END has the helper end by itself within 2 seconds (defaultEndGraceSeconds), else a plain SIGKILL that is no failure; a stream that ends early is told by the exit status (failure(forExitStatus:)), a signal, or "endedEarly".
  - The decoder's refused packets and frames are logged as AUDIO_DECODER_REFUSED, and the file converts all the same.

## The in-app run
<!-- id: ffmpeg-in-app-run; keys: runInProcess, InProcessEngine, SessionStopCheck, RunningClock, Tool.clock, memory floor, FFmpeg_iOS, B18; src: TextMouth/Platform/iOS/Services/FFmpegInProcessRun.swift, TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/InProcessEngine.swift, TextMouth/Services/RunningClock.swift, TextMouth/Base/InProcessEngineWording.swift, TextMouth/Models/FFmpegImportWording.swift, TextMouthFFmpeg/Session/session.c, TextMouthiOSTests/FFmpegInAppTests.swift -->

The iPhone links the Mac's session (FFmpeg_iOS) and runs it in TextMouth's own process.
A decoder's crash would end the app, so the patches, the one decoding thread, and the bounds below matter more than on the Mac.

- **One fork:** `FFmpegAudioConverter.runSession` is where the platforms part: the Mac runs its helper under `WatchedProcess.runStreaming`, and the iPhone `runInProcess` (`#if os(iOS)`).
  Everything else is shared: the plan, the sentences, and `FFmpegHelperStream`, which reads the records and holds every bound.
- **One engine call per record:** The first piece the reader asks for opens the session, and each later one is the session's next record.
  A call takes at most the stall limit, and no more than the run has left.
  The engine is `FFmpegAudioConverter.sessionEngine`, apart from braille's, so a hung call in one never refuses the other.
  `Tool.engine`, `openSession`, `memoryFloor`, and `clock` let a test stand in for each.
- **The stop check** (`SessionStopCheck`): it is asked by FFmpeg's interrupt callback, by the session's reads and seeks of its file (`must_stop` first, AVERROR_EXIT), and at each step.
  It says stop once the engine's call should, or the app has less memory left than the run's floor, and it stays stopped.
- **The memory floor:** Free memory is `os_proc_available_memory()`.
  The floor is 512 MB, twice `av_max_alloc`'s 256 MB, so no allocation between two asks can take the app from above the floor to its limit.
  A run that begins with less than 1 GB free keeps half of what it began with, and FFmpeg's allocation cap is half the floor, at most 256 MB.
  A return of 0 means no limit only in the simulator (`#if targetEnvironment(simulator)`); on a device it means over the limit, and stops the run.
  The stop is a kill for memory, `StopReason.memoryGrew` or `beganShortOfMemory`.
- **The clock** (B18): it is `RunningClock`, which counts only the time TextMouth runs, since iOS keeps the system's clocks counting while it holds the app suspended.
  - A reading adds at most 1 s since the one before, and a 0.25 s heartbeat reads it while a call or run holds it (`hold()`, `release()`).
    So running time counts whole, and only a suspension is cut.
  - `Tool.clock` is the clock a run's whole time is counted by: `RunningClock.app` on the iPhone, and the Mac's braille uses `RunningClock.system`, whole steps.
  - The engine's waiter is the one judge of a call's time: it holds the clock, reads it afresh, sets the stop, and abandons the call a grace later.
    `Call.shouldStop` reads no clock, so work resuming first after a suspension never stops on a stale reading.
- **Abandoned and refused:** A call past its time and grace is abandoned, and the engine refuses every conversion until TextMouth is closed and opened again.
  `InProcessEngineWording` has the two sentences, with `FFmpegImportWording.inAppWork`.
  The first names the stall limit, or the run's whole limit when the time left cut the call.
- **The build:** Clang modules are off for the C files (see [The FFmpeg build](../../developer/building.md#the-ffmpeg-build)), and the app installs no signal handler (FU02).
- **The tests** are in [Formats only ffmpeg reads](../../developer/testing-formats.md#formats-only-ffmpeg-reads).
  The [braille test](../../developer/testing.md#a-test-that-may-crash-the-host) also uses a stand-in for an abandoned call.

## The audio the Mac hands to afconvert
<!-- id: iphone-afconvert-formats; keys: FMT55, Recipe, ofAppleConverted, IPHONE_DEMUXERS, AudioToolbox, HE-AAC, statesItsLength, AIFFMarkerReader; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/ImportAudioConverter+Tags.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Parsers/MPEG4Tags.swift, TextMouth/Parsers/AIFFMarkerReader.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, Scripts/vendor/ffmpeg/build.py, Scripts/ios/sync-info-plist.py -->

The iPhone starts no afinfo and no afconvert, so its import converts their formats with the in-app session; the Mac's path is unchanged.

- **Why FFmpeg for every format, and AudioToolbox for none:**
  - Ogg, Vorbis, and Opus may never reach Apple's decoders, and Opus also comes in CAF, so no container could be handed to AudioToolbox whole.
  - An AudioToolbox call in the app cannot be stopped once it spins, which is why the Mac keeps afconvert in a child; the session asks its stop check before every read and has the engine's limits and memory floor.
  - FFmpeg already held Ogg's demuxer and the Vorbis, Opus, FLAC, AC-3, E-AC-3, MP2, AAC, Apple Lossless, PCM, and ADPCM decoders, and feeds the writer every conversion shares.
  - What it risks is FFmpeg's own: a decoder's crash ends the app ([The in-app run](#the-in-app-run)).
- **The route:** on iOS `ImportAudioConverter.convert` sends every file that is neither FFmpeg's own nor one of TextMouth's readers' to `FFmpegAudioConverter.convert(following: .afconvert)`.
  `FFmpegContainer.ofAppleConverted(fileAt:)` names the demuxer from `AudioContentSniffer`'s reading of the bytes, as afconvert converts by content: 13 containers, WAVE, FLAC, and ADTS among them for a misnamed file.
  `FFmpegContainer.of(fileAt:)`, the Mac's sniff, never names one.
- **The recipe** (`Recipe.afconvert`), where afconvert's result differs from the FFmpeg import's:
  - AAC at the rate `-b` is given on the Mac: the file's bytes over its length (`ImportAudioConverter.target(for:bytes:)`), not the stream's own rate.
  - Both apps add the book's tags to the checked .m4a with `ImportAudioConverter.keepTags`, before its chapters.
    `MPEG4Tags` also reads the native 3GP title, author, performer and genre ([3GPP TS 26.244, section 8](https://www.etsi.org/deliver/etsi_ts/126200_126299/126244/10.02.00_60/ts_126244v100200p.pdf#page=34)).
    The iPhone fills missing fields from the FFmpeg report.
    Extending the iTunes list on an APFS clone (a copy on other volumes) keeps the gapless timing and the audio offsets.
    If the tags outgrow the space before the audio, only the movie header moves to the end.
  - The chapters the Mac keeps, read by hand: an Ogg file's CHAPTER comments, a CAF's markers (`CAFMarkerReader`), and an AIFF-C's (`AIFFMarkerReader`).
  - A raw stream (`statesItsLength` false: AC-3, E-AC-3, MPEG audio, ADTS, AMR) is measured after the decode, not held to FFmpeg's estimate.
  - A mono HE-AAC recording stays mono.
    FFmpeg decodes every HE-AAC stream of one channel to two, since it may hold parametric stereo (HE-AAC's version 2), and no header says for certain that it does.
    So two channels from a header that states one are written as one while every sample of the two agrees, and at the first that differs the file is decoded once more, in stereo.
- **The build:** `IPHONE_DEMUXERS`, `IPHONE_DECODERS`, and `IPHONE_PARSERS` are added for iphoneos and iphonesimulator alone, so the Mac's helper is as it was.
  They add 249,328 bytes to a stripped program: the mov demuxer and what it pulls in about 143 KB, the two AMR decoders 65 KB, iLBC 12 KB, WAVE and Wave64 9 KB, and each other under 5 KB.
- **The plist:** the iPhone offers "Ogg Audio", "Audio Converted at Import", and "ALAC Audio" as the Mac does.
- **MPEG-4 and QuickTime** under a playable extension come here when the header TextMouth reads itself says so (see [Audio the import converts](imports-audio.md#audio-the-import-converts)).
  Their title, author, and the rest come from `MPEG4Tags`, not from FFmpeg.
- **Cue sheets:** no file of these formats but Ogg is measured before its conversion, since `ImportAudioConverter.inspect(_:using:)` asks afinfo for the others, so a sheet that runs past its audio is found only afterwards.

### Where the iPhone's conversion differs
<!-- id: iphone-conversion-differences; keys: readableCopy, iLBC, IMA4, 24 bits in 4 bytes, cafHeader, AVAssetWriter, undecodedSound, refusal; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Parsers/CAFMarkerReader.swift, TextMouth/Parsers/MPEG4SoundTracks.swift, TextMouth/Parsers/AIFFMarkerReader.swift, TextMouth/Parsers/AudioSampleForm.swift, TextMouth/Parsers/OwnAudio/OwnAudioSamples.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift -->

- The iPhone also uses [temporary copies](#temporary-copies-for-ffmpeg) for these recordings.
  - A CAF of IMA4 or iLBC from afconvert has a packet table that states no packets, and the copy's states them.
  - A CAF, Wave64, or misnamed WAVE of whole numbers that don't fill the bytes each takes up, such as 24 bits in 4 bytes, would sound as noise, since FFmpeg goes by the bits and Core Audio by the bytes.
    The copy states the depth of all those bytes (`AudioSampleForm.depthForFFmpeg(bits:bytes:)`), and the .m4a gets the depth afinfo gives the Mac (`ReadableCopy`).
  - An AIFF-C of iLBC has its packets copied into a new CAF, since FFmpeg's AIFF demuxer doesn't take the codec.
    Its tags and markers are read from the AIFF-C itself.
- For [low-delay AAC in CAF](../../user/reads-audiobooks.md#converted-audio-on-the-iphone), `CAFMarkerReader` checks the rate, channel layout and packet length against the AudioSpecificConfig in `kuki`.
  The conversion skips marker and tag bodies so damage there cannot hide the profile.
  FFmpeg reads `aacl` directly, while the copy changes `aace` to the generic AAC name (`aac` followed by a space).
  For either profile, `MPEG4SoundTracks` can reposition the decoder descriptor in the copy when a short length or optional field changes its offset.
  The packets and the delay and padding in `pakt` stay as recorded.
  A program config element can decode to silence and a short LD packet to noise, so these and unsupported profiles keep the advice to use a Mac.
- **What differs from afconvert's file:**
  - The encoder is AVAssetWriter's, not afconvert's, given the same codec, rate, channels, and bit rate.
  - More than two channels are mixed by `OwnAudioSamples.stereoGains`, from the loudspeakers the file names (`channel_mask`), in whose order the session writes them whatever the file's own is (`settle_channels`).
    Of more than eight that the file does not name, each goes to both ears, where the Mac refuses.
  - Opus in CAF is written at 48,000 Hz, FFmpeg's decoding rate, not the CAF's stated rate.
  - A raw stream's estimated length can move the AAC rate one standard step.
- **Refusals:** a file of no audio is `Failure.unreadable`, as where afinfo cannot read it.
  A codec FFmpeg lacks in one of these containers ("apac" and "dvi8" in CAF) is `PhoneImportRefusal.undecodedSound`; Ogg keeps FFmpeg's own sentence, since the Mac decodes no Ogg codec the iPhone lacks.
  A CAF, Wave64, WAVE, or AIFF-C file of samples no Mac decodes either is `Failure.unsupportedSamples`, as there (`ImportAudioConverter.unsupportedSamples(of:)`).

### Tests of the audio the Mac hands to afconvert
<!-- id: tests-apple-converted-audio; keys: FMT55, AppleConvertedImportTests, AppleConvertedContainerTests, AppleConvertedInAppTests, AIFFMarkerReaderTests, same book, damaged copy; src: TextMouthProductionTests/AppleConvertedImportTests.swift, TextMouthProductionTests/AppleConvertedContainerTests.swift, TextMouthProductionTests/AppleConvertedSamples.swift, TextMouthiOSTests/AppleConvertedInAppTests.swift, TextMouthModuleTests/AIFFMarkerReaderTests.swift, TextMouthProductionTests/IOSInfoPlistTests.swift, TextMouthProductionTests/PhoneImportBranchTests.swift -->

- AppleConvertedImportTests is shared with the iPhone's unit bundle, and has one table of what each sample of Ogg, AC-3, E-AC-3, MP2, AMR, 3GPP, AU, AIFF-C, CAF, and Wave64 becomes.
  The Mac runs it with afconvert and the iPhone with its FFmpeg, so a pass on both is the proof that the two make the same book.
  The table's lengths are afinfo's, and the bit rate expected is `ImportAudioConverter.target(for:bytes:)` of the table's facts.
  On the Mac it also checks `CAFMarkerReader` and `AIFFMarkerReader` against afinfo's markers.
- AppleConvertedContainerTests (shared) test the sniff, the recipe, and the chapters as plain values, and read `IPHONE_DEMUXERS` from the build script: each container's demuxer must be there, and none in the Mac's list.
- AppleConvertedInAppTests (`TextMouthiOSTests`) are the iPhone's own: the demuxer each sample is read with, a damaged copy of each sample three ways, Cancel, a stuck call, a raw stream's estimated length, and the refusal of sound only a Mac decodes.
  They also import MPEG-4 files with the sound the iPhone converts and with sound it leaves, and compare the tags and chapters of the books.
- AIFFMarkerReaderTests build their files by hand, with every damage case.
- `AppleConvertedSamples` builds the files no sample holds: a CAF and an AIFF-C with markers, a CAF of a codec FFmpeg lacks, linear PCM of any form in each container, and the damaged copies.

## What is written
<!-- id: ffmpeg-conversion-plan; keys: plan, Apple Lossless, AAC, writeBlocks, tags, form changed, no length; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/FFmpegReport.swift, TextMouth/Services/OwnAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/ImportFailure.swift -->

- The plan (FFmpegAudioConverter.plan(for:fileName:)): the session chose the first sound stream the build decodes that the file marks as default, else the first, less any it was told is encrypted.
  A lossless codec (isLossless(codec:)) becomes Apple Lossless at its depth; anything else, AAC included, is decoded and written again as AAC at its own bit rate (OwnAudioConverter.writeBlocks, the writer TextMouth's own readers use), mixed to stereo when it has more channels.
  `FFmpegReport.bookTags` keeps the title, artist or author, album, genre, date, series and narrator.
  The session limits each value to 4 KB and the reader leaves out a value containing `U+FFFD`.
  Only Ogg uses a stream's tags for fields the file leaves out.
- Sound that changes its form partway (joined recordings) is converted: the session sends each later frame of another rate, channel layout, or sample format through libswresample into the first frame's form, so the stream keeps one form and END counts the frames of that form.
  - The first frame after a change of rate takes the decoder's rate, which FFmpeg's MP3 decoder leaves on the frame one step late.
  - The channel layouts are compared, not only the counts, so 6.0 after 5.1 is converted.
  - It is refused with TMFF_EXIT_FORM_CHANGED (exit 7, FFmpegImportWording.formChanged) only for a rate more than 16 times the first one's, or a sixteenth of it (MAX_RATE_RATIO), a form that cannot be converted, or more than 1,000 changes away from the first form (MAX_FORM_CHANGES).
  - A converted frame is at most 16 MiB (MAX_CONVERTED_BYTES): a longer one is fed to the resampler in slices.
  - In Debug and in the [Mac candidate](../../developer/building-release.md#the-release-candidate-on-github), the helper's `formcheck` mode (TMFF_MODE_FORMCHECK) tests these bounds on frames made up in memory.
    It covers ratios of 16 and 17 to 1 each way, a frame whose conversion would be 268 MB, a frame the resampler holds back, and 1,000 and 1,001 changes.
- Packets the decoder refuses are skipped and counted in END (AUDIO_DECODER_REFUSED), however many: the guard on errors in a row, MAX_ERRORS_IN_A_ROW, counts errors with no packet between them, which a damaged packet never makes, so no file reaches it.
  The session keeps the gap as silence, so the book keeps its length and its chapter marks: the gap is the packets' timestamps' when they go forward and within the bound, else the packets' own lengths.
  The silence is bounded by the file's stated length (an hour when it states none, 12 hours at most) and by the file's size at 1 kbit/s (`silence_limit`); past the bound none is owed and the decode goes on.
  A file with no good packet ends with exit 6 and the damaged sentence.
  END carries no silence length, so the import tells only that part was kept: `Conversion.partlyDecoded` and `FFmpegImportWording.partlyDecodedNotice` join the import's notices, for a single file, a folder, or several tracks.
  A recording made with Windows Media Encoder can have gaps even when the decoder refuses nothing.
  Within the stated ASF duration, `note_asf_gap` compares each forward jump with the time missing since the first frame, counting all samples and silence already written.
  When both exceed 0.2 seconds it fills the shorter interval within the same bounds, keeping the remaining sound at its time.
  Either a filled gap or a refused packet gives the silence notice unless the result is short.
  Refused frames alone leave no silence, so the notice promises none (`partlyDecodedNotice(_:keptAsSilence:)`).
  `ImportRun.audioNotice` keeps the notice when a cue sheet that didn't fit makes the book be published a second time.
- The edge samples are in TestData/format-samples/ffmpeg-edge (see [Formats only ffmpeg reads](../../developer/testing-formats.md#formats-only-ffmpeg-reads)).
- Limits on a source with no length: assumedDuration at 6 kbit/s, and an output cap of max(64 MB, 50 times the file) (unknownLengthOutputCap), refused before running when the volume lacks that and downmixReserveBytes.
  A stated length the file's size can't hold is taken as unknown (believedDuration, AUDIO_INFO_IMPLAUSIBLE).
