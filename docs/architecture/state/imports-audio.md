# Imports: audio
<!-- id: imports-audio; keys: audio import, Ogg, afconvert, afinfo, M3U playlist, audiobook, conversion; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## A manifest's title and author
<!-- id: manifest-title-author; keys: manifest.json, book title, book author, blank title, ZIP name, audiobook folder; src: TextMouth/Parsers/AudioBookParser.swift, TextMouth/Parsers/AudioManifest.swift, TextMouth/Services/FileImportService.swift -->

A manifest's title and author (FR17): publishTracks and AudioBookParser take them through AudioManifest.bookTitle and bookAuthor, which read one that is empty or only whitespace as none, so the name of the ZIP or folder, or Unknown, stands as for a missing one.
The manifest's stored title and author keep every byte.

## Audio the import converts
<!-- id: audio-import-converts; keys: convert audio, Ogg, MP2, AC-3, afinfo codec, sniffer, ZIP of tracks, feed episode; src: TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Parsers/AudioContentSniffer.swift, TextMouth/Parsers/MPEG4SoundTracks.swift -->

`FileImportService.publishReadableBook` runs `convertImportedAudio(of:in:keepingOriginals:run:)` before reading a staged book (step .convertingImportedAudio).
ZIPs, folders, files, playlists and feed episodes share this path, with `BookManifestFile.change` updating names.
ImportAudioConverter.tracksNeedingConversion(in:) (a folder) and needsConversion(among:) (files) choose the tracks, by what each holds.
Their verdict(for:) takes the extension (convertedExtensions: oggExtensions and coreAudioExtensions), then asks mustBeConverted(_:) ([below](#which-files-apples-frameworks-may-open)), and then AudioContentSniffer.kind(of:), which reads a file's first 64 KB by hand with no Apple audio API.
Ogg, AC-3 and E-AC-3, CAF, AIFC, AU, Wave64, AMR, 3GPP audio, and MPEG layers I and II convert.
WAVE (RIFF, RF64, BW64), AIFF, FLAC, MP3, and ADTS AAC are left.
An MPEG-4, QuickTime, or unknown file goes by its first sound track (`playsAsIs(formatID:fileType:bitsPerSample:)`): AAC, Apple Lossless, and MP3 stay, but for Apple Lossless of 20 bits.
The Mac asks afinfo what that track holds, and the iPhone reads it from the header (`isConvertedByItsHeader(_:)`).
The iPhone leaves every codec that isn't in `codecsConvertedFromMPEG4`.
An MPEG-4 header has one name for MP1, MP2, and MP3, so `MPEG4SoundTracks.firstCodec(in:)` tells them by the frames that start the track's first eight chunks, four bytes of each.
Where those can't be read or don't agree, it is MP3, as the header says, and stays.
On the Mac, Apple's readers find no sound in MPEG audio that the header names by MPEG-4's number (`mp4a` with object type 0x69 or 0x6B, as ffmpeg writes it), MP2 or MP3, so the check after the import refuses such a file.
They read it under QuickTime's own codes, `.mp2` and `.mp3`.
So an Ogg file named .m4a, an .m4b of Opus, or an MP2 feed episode named .mp3, is converted.
Before its tags are read, a source that is only in the cloud is brought here, by reading a byte of it, since nothing can look inside it until then.
A DAISY talking book's chapters are named from their audio before this conversion (see [Imports: DAISY 3 books](imports-daisy.md#naming-a-talking-books-chapters-at-import)).
So a book whose audio is converted and never decoded in the app (`AudioFormatExtensions.isNeverDecodedInApp`: Ogg, MP2, AC-3, and the rest of the converted formats but CAF) is not named.
A CAF book is, and `finishingImport(afterNaming:)` lets its conversion finish after a Cancel that stopped the naming.

## Reading a source's audio facts
<!-- id: reading-source-audio-facts; keys: afinfo, afconvert, AAC, Apple Lossless, bit rate, bit depth, SourceInfo; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift -->

ImportAudioConverter reads a source's facts from OggHeaderReader for Ogg (Vorbis, Opus, or FLAC), and from AudioFileInfo for the rest: afinfo -x -r, run by WatchedProcess.runCapturingOutput, gives the container, codec, channels, sample rate, bit depth, length, and whether it names a channel layout.
The channels are the track's own count, but for parametric stereo (HE-AAC's version 2), whose track counts the one channel that is stored: there it is the count of the richest format afinfo lists, the two that afconvert writes.
No Apple audio API opens the source in TextMouth's process.
AudioFileInfo.parse(xml:) first replaces every byte sequence that is not UTF-8 with U+FFFD.
afinfo prints a path with a letter outside ASCII as bytes that are not UTF-8 in the alert of a property it could not read, and XMLParser would refuse the whole answer for a book in a folder named "Café".
The plan, plan(for:info:), is leaveAsItIs, convertToAAC, or convertToAppleLossless when the codec keeps every bit (SourceInfo.isLossless: lpcm, alac, flac).
The target, target(for:bytes:), gives AAC the source's average bit rate (bytes × 8 ÷ duration) rounded up to the next standard rate (bitRate(averaging:channels:accepted:), 64 to 192 kbit/s for stereo, half for mono) at its own sample rate where AAC takes it (sampleRate(for:)).
It gives Apple Lossless the smallest of 16, 24, or 32 bits that holds the source's samples (appleLosslessBitDepth(forBitsPerSample:): 24 for 17 to 20 bits too, and when the depth is unknown or the samples are floating-point).
A 20-bit Apple Lossless file is no longer played as it is: playsAsIs(formatID:fileType:bitsPerSample:) converts it, since AVAssetReader cannot read one.
Arguments from afconvertArguments(from:to:info:target:) never pass -c, since afconvert refuses it for AAC above stereo.

## Which files Apple's frameworks may open
<!-- id: apple-frameworks-guard; keys: isNeverDecodedInApp, mustBeConverted, XiphAudio, MPEG4SoundTracks, MPEG4Boxes, Opus, Vorbis, reference movie; src: TextMouth/Parsers/AudioFormatExtensions+Sniffing.swift, TextMouth/Parsers/XiphAudio.swift, TextMouth/Parsers/MPEG4SoundTracks.swift, TextMouth/Parsers/MPEG4Boxes.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/Services/AudioEditing/AudioEditComposition.swift, TextMouth/Services/TranscriptionEngine.swift, TextMouth/Services/TranscriptionService.swift, TextMouth/Services/ObjCException.swift -->

No file that holds Ogg, Opus, or Vorbis reaches an Apple framework inside the app, whatever its name, on either app (B06, B88).

- **`isNeverDecodedInApp(_:)`** is what every reader asks right before AVFoundation or AVAudioFile opens a file: the player, AudioMediaProbe, the tag and chapter readers, the audio editor, and the transcriber.
  It is true for a converted extension but TextMouth's own CAF, for a file that holds such sound, and for one whose bytes can't be read now.
- **`ObjCException.openAudioFile(forReading:)`** opens a listener's own file as an AVAudioFile: it asks `isNeverDecodedInApp` first, and then for `framePosition` once inside `catching(_:)`.
  A FLAC whose header names a block of 1 to 16 samples opens, and raises an Objective-C exception at that first question, which ended the app (B331).
- **`mustBeConverted(_:)`**, which a conversion goes by, is false for that last kind, since nothing could convert the file either.
- **`XiphAudio.isIn(_:)`** looks into the file, and answers nil when it can't: the file is only in the cloud, can't be opened, or a read fails.
  Any other answer is kept until the file changes.
  It finds Ogg, behind ID3v2 tags too, as AVFoundation does; a container only FFmpeg reads; a CAF that names either codec; and either codec in any sound track of an MPEG-4 or QuickTime file.
- **`MPEG4SoundTracks`** reads each sound track's codecs from the movie header, a compressed one too, through `MPEG4Boxes`, which steps over the media and looks at 10,000 boxes at most.
- **What can't be told keeps the frameworks out as well:** a header that is cut off, lies about a box's length, or passes the reader's limits, and a sound track that doesn't say what it holds.
  So do a CAF that doesn't begin with its `desc` chunk, and a QuickTime reference movie, in whose place AVFoundation plays the file it names.
  AVFoundation plays no file with a header cut off or lying, measured with AAC, so none that plays is refused for it.
- **Tests:** `MPEG4SoundTracksTests` and `XiphAudioTests` (TextMouthModuleTests) build such files by hand, and `AudioContentTests` asks the guard and the import.

## Probing an audio file's duration
<!-- id: probing-audio-file-duration; keys: audio duration, unplayable audio, AVAssetReader, decode check, header length, hung read, Swift concurrency pool; src: TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/AudioSampleForm.swift -->

AudioMediaProbe.duration(of:) (Parsers/AudioMediaProbe.swift) tells how long an audio file plays or why it cannot be played, and decodes the opening and the last second of its track to confirm its header.
AudioBookParser and BookContentAnalysisService reach it through AudioMediaProber, and ImportAudioConverter directly.
That decoding check runs on a concurrent dispatch queue of its own, never in Swift's concurrency pool, where a read that never returned (copyNextSampleBuffer() on a GitHub runner) held one of its few threads for good.
The probe waits for it 60 seconds at most (decodeDeadline), then marks the job abandoned, and the file passes on its header's length.
The deadline calls none of the check's readers (cancelReading() must not run beside copyNextSampleBuffer(), B55): the check sees the mark between its calls, cancels its own reader, and answers nil.
The deadline holds the job weakly, so a check that answers frees the asset and track at once.
A decode that fails at the opening is told as damage, unless the track's own description names a form of samples the decoders do not read (AudioSampleForm.isDecodable, B15): then the problem is .unsupportedSamples.
The form is looked at only after the decode has failed, and only for linear PCM, so a Mac that decodes a form never refuses it, and a description that is not believed (a depth past 128 bits, or a frame too small for its channels) leaves the file to the damage checks.
The table was decided by test on macOS 26: integers of 8, 12, 16, 20, 24, and 32 bits and floats of 32 and 64 bits read; integers of 33, 40, 48, and 64 bits and floats of 16 and 24 bits are refused, and no CAF of 8-bit or 128-bit floats opens.
AudioMediaProblem.sentence(file:container:) says it with AudioSampleFormWording.refusal, where the other problems complete the damage sentence.
The sentence is "“Talk.wav” uses 64-bit integer samples, which TextMouth can't play.
  Convert it to 16-bit or 24-bit integer samples, then import it again.", and a float says "16-bit floating-point".
FileImportService.describedAudioFailure passes the refusal through for a single file (AudioParseError.refusesAValidFile), and AudioBookParser for a track.

## Audio of more than two channels
<!-- id: audio-more-than-two-channels; keys: surround, 5.1, downmix, channel layout, centre channel, assumedLayouts, afconvert --mix, disk space; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Parsers/OwnAudio/OwnAudioSamples.swift -->

Audio of more than two channels (maximumChannels is 2) takes two steps (write(_:to:info:target:using:)):
- downmixArguments writes a hidden stereo CAF ("`.<UUID>.audio-downmix.caf`", linear PCM, 16 bits for AAC and the lossless depth (24 for 17 to 20 bits), with -c 2 --mix, because without --mix afconvert drops channels by position and a PCM source's centre came out silent), and
- afconvertArguments encodes that file, which is removed as soon as the second step ends.

Before the first step the volume's free space must hold the PCM file and a 512 MB reserve (downmixBytesNeeded(duration:target:), Failure.notEnoughSpace).
Of a source that names no layout (AudioFileInfo.hasChannelLayout), afconvert would keep the first two channels, often not the speech.
So for three to eight channels downmixArguments names the usual layout, `-l MPEG_5_1_A -l Stereo` for six (OwnAudioSamples.assumedLayouts, which both apps mix by), and with more the source is refused (Failure.unlabelledChannels).
Apple's normalized mix puts the centre in both channels about 10.7 dB down for PCM and 13.7 dB down for AC-3, measured on macOS 26.3.1.

## What watches a conversion
<!-- id: what-watches-conversion; keys: watchdog, time limit, output cap, stall, afconvert limits, afinfo limits, lying header, converted file check; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift, TextMouth/Parsers/AudioSampleForm.swift, TextMouth/Parsers/CAFMarkerReader.swift -->

What watches a conversion: afconvert gets

- 60 seconds plus a tenth of the track's length,
- 1 GiB,
- a stall allowance of 20 seconds,
- the default processor-time allowance, and
- an output cap of four times what it should write and 16 MB more (outputCap(of:duration:target:)), set as Limits.maximumOutputBytes.

The expected output is the AAC rate times the length, 320 kbit/s where the encoder chooses, or for Apple Lossless and the downmix's PCM the length times rate, channels, and bytes a sample.
AudioFileInfo.read(_:using:) gets 30 seconds plus one for each 20 MB, 512 MiB, and a cap of 1 MiB on what afinfo prints.
It believes a length only up to a year and only as far as the file's bits at the codec's lowest bit rate allow (isPlausible(inFileOfBytes:), logged as AUDIO_INFO_IMPLAUSIBLE), so a lying header cannot lift the time limit or the cap.
A file it cannot read is Failure.unreadable.
AudioFileInfo.sampleForm names the form of linear PCM from afinfo's bit_depth and data_type (only "integer" or "float"), with max_packet_size and interleaved to check the frame holds the channels.
When afconvert itself ends with a status above zero on a source whose form no decoder reads, ImportAudioConverter.convert throws Failure.unsupportedSamples (the same sentence) in place of "the converter ended with code N"; a kill or a failure to start keeps its own failure.
It throws the same for a CAF, Wave64, WAVE, or AIFF-C file that afinfo doesn't open whose own header names such a form (unsupportedSamples(of:), by CAFMarkerReader, WaveHeader, and AIFFMarkerReader): 128-bit samples, and a CAF's 8-bit floats.
AUDIO_CONVERSION_KILLED and AUDIO_INFO_KILLED are storage events.
The converted file is written under "`.<UUID>.audio-conversion.m4a`", checked by AudioMediaProbe, and only then named.
Past 0.2 seconds short (`soundLengthError`) it counts as decoded in part and logs AUDIO_CONVERTED_SHORT; past a second and half a percent (`allowedLengthError(for:)`) it is refused (B266).
A raw stream (AC-3, E-AC-3, MP2, AMR) is never told of as short: it states no length, and afinfo's may count what isn't sound (`FFmpegContainer.statesItsLength`).

## Kept originals
<!-- id: kept-originals; keys: Keep Original, keep original audio, setting, hidden folder, Export original file, converted audio, feed episode; src: TextMouth/Services/ConfigService.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/BookExportService.swift, TextMouth/Models/ConvertedOriginalWording.swift -->

Kept originals: with the setting on (ConfigService's keepsOriginalOfConvertedAudio, read by keepsOriginalsOfConvertedAudio(feedLink:), and never for a feed's episode), convertImportedAudio moves each source into the package's hidden .convertedOriginals folder.
That is in place of removing it (removeSources(of:)).
The conversion of a book already in the library has a rule of its own (see [A library book's audio converted](imports-audio-temporary-names.md#a-library-books-audio-converted)).
ImportAudioConverter.keepSources(of:from:inPackage:) keeps each source under its path from the book's folder of tracks, or by its own name for a single file.
The folder is hidden so that every track scan passes it by and FileImportService.isPackageContentName refuses it; a kept Ogg file is never opened, and BookExportService.convertedOriginalItem copies the files out as Export's Original file.
ConvertedOriginalWording holds the setting's words.

## Package track scans
<!-- id: package-track-scans; keys: TrackScan, track scan, packageTrackExtensions, stray audio file, chapter count, Ogg books, AIFC, own CAF; src: TextMouth/Parsers/AudioBookParser.swift, TextMouth/Models/Book.swift, TextMouth/Services/ImportAudioConverter.swift -->

Package track scans: AudioBookParser.audioFiles(in:scan:) takes a TrackScan.
The import's scans (.importing) take every audio format (BookFormat.audio.fileExtensions, which ends with coreAudioExtensions), since they run before the conversion.
A package's scans (.package: loading the reader, re-analysis, a manifest edit, the library's checks) take BookFormat.packageTrackExtensions, which leaves out the formats the import converts (coreAudioExtensions).
So a stray .aifc, .au, or .ac3 left in a package is neither played nor counted as a chapter.
Ogg stays, since the library converts the Ogg books it holds and that conversion needs their tracks found.
TextMouth's own CAF is taken by its name and place (isOwnCAF(atPath:)).

In an archive with neither a manifest nor a cue sheet that arranges the tracks, `arrangeByTrackList(among:in:)` tries its one spreadsheet (FR59).
`AudioTrackList` matches each cell with a track the import has found, never opens one as a path, and gives nothing when a file or number is unclear.
What it gives is written into staging as an ordinary manifest without pauses, so the conversion and the index know of no other case.

## TextMouth's own TTA, WavPack, and Monkey's Audio readers
<!-- id: own-audio-readers; keys: OwnAudioFormat, OwnAudioConverter, TTADecoder, WavPackDecoder, MonkeysAudioDecoder, OwnAudioError, .wvc, APEv2; src: TextMouth/Parsers/OwnAudio/OwnAudioFormat.swift, TextMouth/Parsers/OwnAudio/OwnAudioSource.swift, TextMouth/Parsers/OwnAudio/OwnAudioTags.swift, TextMouth/Services/OwnAudioConverter.swift, TextMouth/Parsers/OwnAudio/WavPackUnpack.swift, TextMouth/Parsers/OwnAudio/MonkeysAudioDecoder.swift, TextMouth/Parsers/OwnAudio/TTADecoder.swift, TextMouth/Platform/iOS/Services/OwnAudioMemoryWatch+iOS.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift -->

- Owner: OwnAudioFormat (trueAudio, wavPack, monkeysAudio) tells a file by its signature, after any ID3v2 tag (OwnAudioFormat.of), and gives each reader a decoder (format.decoder(of:companion:)).
  The readers are Swift ports of BSD-licensed decoders (the TTA hardware players library 1.2, WavPack 5.9.0, and Monkey's Audio SDK 13.47), compiled into both apps from TextMouth/Parsers/OwnAudio.
  Their notices ship in Licenses/TrueAudio (README and COPYRIGHT), Licenses/WavPack, and Licenses/MonkeysAudio.
- The import: these files always convert (their extensions are in ImportAudioConverter.ownReaderExtensions and convertedExtensions), and one under another name is caught by its bytes; FFmpegAudioConverter.converts(_:) says no for them.
  OwnAudioConverter.sourceInfo(of:) reads the header, refuses a length past a year as damaged, and returns the chapters of an APEv2 Cuesheet item (chapters(in:lasting:), by CueSheet and CueSheetArrangement.heading).
  OwnAudioConverter.write decodes block by block (framesPerAppend) into an AVAssetWriter that sees only PCM made here.
  A lossless source is written as Apple Lossless at its depth, a source of 17 to 20 bits at 24 (appleLosslessBitDepth, since the writer's 20-bit files fail the media check), a float at 24, and a hybrid WavPack file without its .wvc as AAC.
  More than two channels are mixed to stereo (OwnAudioSamples.stereo).
- `OwnAudioConverter.companion(of:)` finds the matching `.wvc` beside a `.wv`, [as a Kindle book's page file is found](imports-kindle.md#page-files-apnx).
  A `.wvc` in an audiobook's archive that fits no track keeps the archive (`audioArchiveLeftovers`).
  The import copies, keeps or removes both together.
  `OwnAudioError.companionDamaged` names a bad correction.
- Untrusted input: OwnAudioBytes reads with pread(2) and never maps a file, every read is bounds-checked, arithmetic wraps or converts with checks, and each loop is limited by what the file holds, so a crafted file ends in an OwnAudioError, never a trap.
  Allocations are capped before they are made: a Monkey's Audio frame by the SDK's own limits (MonkeysAudioDecoder.mostFramesPerFrame: a million frames of audio, ten million at Insane) and maximumSamplesPerFrame.
  Stop is seen between blocks and in the writer's wait, and the decode runs off the main actor.
- Header shifts: WavPack files of 12 or 20 valid bits, or of 24 in 32, are shifted back to their own width after the unpack, so the samples handed to the encoder are exact (review10 finding 1).
- Not read: Monkey's Audio before 3.99 and WavPack before 4 (refused with their sentences), True Audio with a password or of floats, DSD, and a later WavPack block that changes the first block's sample format (crafted files only).
- The iPhone runs the same readers and conversion, with no helper program (see [What the iPhone's import refuses](../platforms-phone-interface.md#what-the-iphones-import-refuses)).
  A crafted header may ask for a frame of 24 million samples, about 200 MB, and four conversions of one ZIP run at once, so before each block `OwnAudioMemoryWatch` asks `SessionMemoryFloor`, as FFmpeg's in-app run does.
  A conversion that crosses the floor ends with FFmpeg's memory sentence in `ImportAudioConverter.Failure.killed`: "Converting a.ape was stopped because the app's memory grew by more than 700 MB while it ran."
  The Mac has no such watch.
  `Conversion.missingCorrection` records a lossy WavPack decode.
  `conversionNotice` names the first such recording per book and suggests its correction if one exists.

## Audio only ffmpeg reads
<!-- id: audio-only-ffmpeg-pointer; keys: WMA, Matroska, WebM, FFmpeg; src: TextMouth/Services/FFmpegAudioConverter.swift -->

The formats macOS cannot read (WMA, Matroska, WebM, and the rest) are converted by the FFmpeg built into the app: see [Imports: audio only FFmpeg reads](imports-audio-ffmpeg.md).

## Playlists
<!-- id: playlists; keys: playlist import, .m3u, m3u8, folder book, duplicate playlist, skipped entries, Book Imported alert, streaming playlist; src: TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/PLSAndXSPFPlaylist.swift, TextMouth/Parsers/PlaylistImportWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

`importPlaylistWithReport` builds a folder book through `publishTracks`.
`M3UPlaylist.read(at:)` takes up to 4 MiB, using UTF-8 for M3U8 and `TextFileDecoder` for M3U.
It reads `#PLAYLIST`, `#EXTINF` and `#EXT-X-` lines.
Streams and lists of web addresses alone fail with `PlaylistImportError.streaming` or `.onlyWebAddresses`.
`resolve(inFolder:)` accepts only files that `realpath` puts inside the playlist's folder.
Each skipped entry has a reason.

- a web address,
- a Windows drive,
- a path outside,
- a missing entry,
- a folder,
- a file that is not one of BookFormat.audio's extensions,
- anything hidden or not a regular file, and
- a repeat (distinctTracks(of:) counts a second spelling of one file as a repeat).

PLS and XSPF files (FMT12, PLSAndXSPFPlaylist.swift) are read into the same M3UPlaylist, so the rest is one path with the same folder rule and web-address refusal.
PLS is read by file number (FileN, TitleN), a repeated number keeping the first, and names no playlist, so the book takes its file's name.
XSPF takes each track's first location, resolved against xml:base, and the playlist's title names the book; its creator is ignored.
A .pls that is a W3C pronunciation lexicon is refused with PlaylistImportWording.pronunciationLexicon(fileName:importedIn:): "“FILE” is a pronunciation lexicon, not a playlist.", then where Import Rules… is: the Text tab of the Mac's Settings, or under Text in the iPhone's.
The [iPhone checks for missing tracks](imports.md#files-chosen-together-on-the-iphone) before the shared `PlaylistImportError.noTrack` check.
Staging preserves each track's relative path and writes the order and titles into an `AudioManifest` for the folder importer's checks and conversion.
The book is known by folderHash over the tracks' paths and the playlist's own file name, each with the MD5 of its bytes, so the same playlist imported twice is a duplicate.
ImportedBook.isFromFolder is set, so mayDeleteOriginal is false.
ImportedBook.notice holds PlaylistImportWording.notice(playlistName:skipped:) (at most 10 entries named within 600 characters, each location at most 60 characters, a file name of more than 40 shortened in its middle), which ImportedBook.announcement(warning:) joins to the warning.
The library presents it under ImportProgressWording.bookImportedTitle ("Book Imported", where a failure's alert says "Error") and does not open the book.

## OggHeaderReader
<!-- id: oggheaderreader; keys: Ogg header, granulepos, chained Ogg, multiplexed stream, Ogg tags, Ogg duration, page CRC, cover art; src: TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Services/AudioPlaybackService.swift -->

OggHeaderReader (Parsers/OggHeaderReader.swift, REV17a) reads an Ogg file's codec (Vorbis, Opus, or, since FMT09, FLAC), channels, sample rate, bit depth (FLAC), length, and tags from the file's own bytes.
Ogg FLAC's first packet (identifyFLAC) is the mapping header, "fLaC", and the STREAMINFO block, which gives the rate, channels, bits a sample, and total samples.
The length is the last granule position, refused when STREAMINFO's total differs from it by more than a second.
Its tags are the VORBIS_COMMENT block among the header packets (flacTags).
Its read(at:) takes the first 256 KB (headLength) and the last 70,000 bytes (tailLength) and hands them to parse(head:tail:), which is pure and bounded whatever the bytes are.
A page counts only when it lies wholly inside the bytes and its CRC-32 checks (crc(of:)), so a stray "OggS" in audio data costs nothing, and at most 256 rejected candidates are tried in the tail.
It takes:

- the identification packet of the Vorbis, Opus, or FLAC stream among the leading start-of-stream pages (audioStream(in:)),
- the length from the last page of that same stream in the tail, less the granule position the stream starts at (StreamStart.startOffset), and
- the tags from its comment packet.

audioStream(in:) walks the leading start-of-stream pages: a multiplexed file begins with one such page for each stream, and an Ogg Skeleton stream's fishead may come first.
So the walk goes on while pages have the start flag, and a page that fails its checks ends it.
The first serial whose first packet identify accepts is the stream.
Speex, Theora, or an unknown codec gives nil.
A page of another stream, as in a multiplexed file, is passed over in the tail, so a chained file whose tail holds only another stream's pages gives nil.
StreamStart.startOffset is 0 for a stream that begins at the start of its recording, more for one cut from a longer stream, as a live broadcast joined an hour in.
The tags are title; artist, else performer; album; genre; date.
A comment packet over 256 KB, cover art say, gives empty tags.
A length over a year (maximumDuration) gives nil, so no later Int(seconds) can overflow, and Opus always reports 48,000 Hz.
The start offset is found as libvorbisfile and opusfile find a stream's first sample (startOffset(of:codec:)).
Its lead(of:headerCount:in:) gathers the stream's packets from its first page through its first audio page, passing over up to maxAudioPagesWithoutGranule (16) pages that complete one without a granule and stopping, keeping what it has, at the first page that fails its checks.
The first audio page is the first page after the header packets (3 for Vorbis, 2 for Opus) that completes an audio packet and has a granule position of 0 or more.
The offset is that page's granule less the samples its packets produce, never below 0.
Opus counts each packet's frames from its TOC byte (RFC 6716), a packet over maxOpusPacketSamples (5,760) being invalid.
Vorbis counts a quarter of each packet's block size plus a quarter of the previous packet's, the first packet giving none, from the identification packet's block sizes and the setup packet's modes.
It is 0 when anything cannot be read, and an offset past the last granule is ignored. streamStartOffset(inHead:) gives tests the offset.
The metadata readers use it too, through AudioPlaybackService.metadataAsset(for:) ([media playback](media-playback.md)).

## WatchedProcess
<!-- id: watchedprocess; keys: child process, watchdog, ulimit, process timeout, reaper, kill children, afconvert; src: TextMouth/Platform/macOS/Services/WatchedProcess.swift, TextMouth/Platform/iOS/Services/WatchedProcess+iOS.swift, TextMouth/Services/AudioEditing/FFmpeg.swift, TextMouth/Base/StopReason.swift, TextMouth/Base/CountWording.swift, TextMouth/Services/PlaybackMemoryGuard.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

`WatchedProcess` starts a system or bundled helper through `/bin/sh`, which sets the processor-time limit with `ulimit -t` and then replaces itself with the helper.
The process ID the watchdog tracks therefore stays the same.
The limit is `Limits.maximumCPUSeconds` or, by default, four times `maximumSeconds`.
A child the kernel ends at that limit (SIGXCPU) is reported as KillReason.usedTooMuchProcessorTime.
The same shell also sets the kernel's file-size limit (ulimit -f, whole kilobytes: fileSizeLimitForShell(_:)) from Limits.maximumOutputBytes, and the watchdog kills a child whose watched file passes that cap (KillReason.wroteTooMuch, "its output passed N MB").
A child the kernel ends at the limit (SIGXFSZ) is reported the same way, since the watchdog's look (Limits.pollInterval, 0.25 s for every watched run) still lets a fast writer put hundreds of megabytes on the disk between two looks.
For filters and MP3 encoding, the Mac starts the installed ffmpeg directly so a shell cannot interpret a damaged program as a script.
The watchdog checks processor time with each memory reading and keeps the first 64 KiB of standard error.
Both runs may take the length of the recording plus a minute.
The MP3 encoder may hold 1 GiB and go a minute without writing.
A filter such as areverse can read the whole stretch before it writes, so filters get the full time even without output and room for the stretch at double precision above the same 1 GiB.
The call runCapturingOutput(_:arguments:limits:maximumOutputBytes:...) keeps what a child prints (afinfo's).
Its standard output goes to a new hidden `.<UUID>.watched-output` file in the temporary directory.
That file is the watched file, capped at maximumOutputBytes (1 MiB unless asked otherwise) and removed however the run ends, by an exit, a kill, a failure to start, or a cancellation.
Here output is not progress, so the stall clock runs from the child's start, and a child that prints without end still ends at its time limit while one that prints only when it ends (afinfo) is not killed for being silent.
The call runStreaming(_:arguments:watching:limits:...:reading:) hands what a child writes to its standard output to a reader as it comes, through a pipe (PipeReader), for the FFmpeg helper.
Nothing is staged in a file, and the kernel's file-size limit never applies, since the child writes a pipe.
The watched file is the one the reader writes (watching: nil for none), and the reader counts its cap too.
A reader that fails gets the child killed at once; one that returns has the child end by itself within endGraceSeconds (defaultEndGraceSeconds, 2), else a SIGKILL that is not the watchdog's: its Ending is a signal, never .killed.
A KillReason is a StopReason (TextMouthBase), which the failures hold: its clause says it in the interface's language, its words in English for the debug log.
Both count the seconds, so a limit of one second reads "1 second".
The watchdog's clock is ProcessInfo.systemUptime, which never runs backwards, so a sleep or a change of the wall clock never ages a healthy child.
ChildGate holds the child's pid and whether its task was cancelled under one lock, so a cancellation and the child's start meet in either order and the child is killed all the same, and a task already cancelled starts no child.
Every running child is in a registry that terminateAll() kills with SIGKILL, taking a short lock and never waiting for a child.
Both applicationWillTerminate and PlaybackMemoryGuard.quitAtOnce() call it.
Its startReaper(watching:parent:) starts a /bin/sh loop that checks each second and kills the child once TextMouth's own pid is gone, however TextMouth went (quit, force-quit, or the memory guard's _exit), and ends by itself when the child does.
A reaper that cannot start is not an error for the run.

## OrphanedConversionSweep
<!-- id: orphanedconversionsweep; keys: orphan sweep, leftover afconvert, leftover afinfo, launch cleanup, libproc, stale temporary files, storage log; src: TextMouth/Platform/macOS/Services/OrphanedConversionSweep.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

OrphanedConversionSweep (Platform/macOS/Services/OrphanedConversionSweep.swift) deals with the converters an earlier TextMouth left running.
applicationDidFinishLaunching calls sweepInBackground() once, on a utility queue and never in a hosted test.
It lists the processes through libproc, reading each command line with sysctl(KERN_PROCARGS2), and kills with SIGKILL each one that:

- is /usr/bin/afconvert,
- is run by the current user,
- is an orphan (parent pid 1), and
- has as its last argument a hidden temporary output name of TextMouth's.

That name is a last path component that starts with "." and ends with one of the suffixes ImportAudioConverter.isTemporaryName(_:) knows, with something between: .audio-conversion.m4a, the .ogg-conversion.m4a an earlier version used, and .audio-downmix.caf.
One OGG_ORPHAN_SWEPT line counts what it killed.
The second sweep, sweepAfinfoInBackground() (FMT09, also called at launch, never in a hosted test), kills with SIGKILL each /usr/bin/afinfo that:

- is run by the current user,
- is an orphan, and
- has as its standard output, descriptor 1 (ProcessSnapshot.standardOutputPath, read with proc_pidfdinfo and PROC_PIDFDVNODEPATHINFO), a hidden `.<UUID>.watched-output` file (WatchedProcess.outputFileSuffix; shouldKillAfinfo).

It also removes from the temporary directory each such regular file more than an hour old (sweepCapturedOutputFiles(in:)).
One AFINFO_LEFTOVERS_SWEPT line, in the storage category, counts what it did.

## Files of the audio the import converts
<!-- id: files-audio-import-converts; keys: file list, audio import files; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift, TextMouth/Platform/macOS/Services/OrphanedConversionSweep.swift, TextMouth/Parsers/AudioContentSniffer.swift, TextMouth/Parsers/NeroChapterReader.swift, TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/PlaylistImportWording.swift, TextMouth/Models/ConvertedOriginalWording.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Services/BookExportService.swift, TextMouth/Models/Book.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/Resources/Info.plist -->

The files are the paths in this section's marker.

The names a conversion is written under, and how a final name is chosen, are in [Imports: temporary names of audio conversions](imports-audio-temporary-names.md).
