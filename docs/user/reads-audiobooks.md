# What TextMouth reads: audiobooks
<!-- id: reads-audiobooks; keys: audio formats, M4B, MP3, convert, afconvert; src: TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Models/Book.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).

## Single audio and video files
<!-- id: single-audio-video-files; keys: MP3, M4A, M4B, WAV, AIFF, FLAC, ALAC, MP4; src: TextMouth/Models/Book.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/AudioFileInfo.swift -->

- TextMouth plays single files in MP3, M4A, M4B, WAV (RF64 and BWF too), AIFF, FLAC, ALAC, or AAC format, and video files in MPEG-4 (.mp4), M4V, or QuickTime (.mov) format, whose sound alone plays.
- It plays these as they are, except an MPEG-4 or QuickTime file whose sound is not AAC, Apple Lossless, or MP3, which it converts like the audio below.
- The title and author in a file's tags, a FLAC file's too, become the book's.

## Speed and pitch
<!-- id: audiobook-speed-and-pitch; keys: Audio speed, Audio pitch, time-pitch, 93 ms, delay, FR81, AirPlay; status: incomplete; issues: FU47; src: TextMouth/Services/AudioPitch.swift, TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift -->

An audiobook's speed and its pitch are set apart.
- Speed runs from 0.25 to 4 times in steps of 0.05, and pitch from 0.5 to 2 times in steps of 0.05.
  Pitch changes the sound of the recording, higher or lower, without changing its speed.
  Both sliders stand first in Book Settings (see [Reader windows](reader-windows.md#a-books-own-settings)), and their defaults in the Playback tab of Settings (see [Settings](settings.md#audiobooks)).
- A book keeps its own pitch in the field that holds a text book's voice pitch, as it keeps its speed in the field of a text book's speed.
  A TextMouth from before audiobooks had a pitch, reading such a book, would speak Where Am I? at that pitch (read from the code, not tried).
- At pitch 1, the recording is played as it was before audiobooks had a pitch.
- A pitch never reaches the voice: Where Am I? and the other words TextMouth speaks in a voice keep the voice's own pitch.

At a pitch other than 1 you hear all of the recording, though the sound comes 93 milliseconds after the player's clock, 85 at 48 kHz (FU47):
- The last word of each file, and of each DAISY clip, is heard whole.
- After a pause or a change of speed the book goes on from where you last heard it.
- The place saved, Where Am I?, bookmarks, the chapter shown, and the transcript following are those of what you hear, within about two hundredths of a second.

What such a pitch costs:
- Each start, by Play, a skip, a chosen chapter, or a change of speed, takes about a third of a second to sound, where pitch 1 takes less than a tenth.
  Changing the speed again before the sound is back costs no more.
- The pause between two files of a book, or between two clips of a DAISY chapter that do not run on, is about a third of a second longer.
  If the next file takes time to load, the pause can be longer still.
- If the Mac has no unit to shift pitch with, or one that can't take the recording's format, the book plays at its own pitch and the debug log says AUDIO_PITCH_BYPASSED (see [The diagnostic logs](library-logs.md)), and AUDIO_PITCH_FAULTS when part of its audio could not be shifted.
- When you change the pitch from 1 just as a file starts, TextMouth waits until it can play at the new pitch.
  If the player says it is playing but its clock stops moving, TextMouth stops playback after about 8 to 10 seconds with "Playback stopped: the audio stopped responding.
  Press Play to try again; if it stops again, quit and reopen TextMouth."

Not yet checked:
- Pitch over AirPlay, and across a switch between AirPods and the Mac, which may skip up to 93 milliseconds and add 93 of silence.
- Whether a moment is left out as you first change the pitch from 1 while a file plays.

## Audio that TextMouth converts as it is imported
<!-- id: audio-that-textmouth-converts-as; keys: afconvert, afinfo, Ogg, AC-3, AMR, MP2, CAF, Wave64; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/ImportAudioConverter+Tags.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Models/ConvertedOriginalWording.swift -->

- TextMouth converts audio as it is imported, since macOS can decode it but TextMouth does not play it as it is, in these formats:
  - Ogg (.ogg, .oga, or .opus, holding Vorbis, Opus, or FLAC audio).
  - AC-3 (.ac3).
  - E-AC-3 (.ec3, .eac3).
  - MP1 and MP2 (.mp1, .mp2, .mpa).
  - AMR (.amr, .awb).
  - 3GPP audio (.3gp, .3g2, .3ga).
  - NeXT/Sun audio (.au, .snd).
  - AIFC (.aifc).
  - CAF (.caf).
  - Wave64 (.w64).
- Each file becomes an .m4a file in the book's package, and only that file is played.
  Both apps copy the title, author, narrator and series they can read from the source into the .m4a for other players.
  With a series name, they copy a whole number from 1 to 32,767.
  If the tags cannot be written, you still get the audio.
- A file is converted wherever it comes from: a single file, a ZIP, a folder, a playlist, or a feed's episode.
- The book's package keeps only the converted file, unless Keep originals of converted audio is on in the Storage tab of Settings (see [Settings: the Storage tab](settings-storage.md)).

### What a file holds decides
<!-- id: audio-content-decides; keys: sniffing, extension, Ogg named m4a, header length, sample rate, tags; src: TextMouth/Parsers/AudioContentSniffer.swift, TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/XiphAudio.swift, TextMouth/Parsers/MPEG4SoundTracks.swift, TextMouth/Services/ImportAudioConverter.swift -->

- What a file holds decides, not its extension.
- An Ogg file named .m4a, or an MP2 feed episode saved as .mp3, is converted all the same.
- So is an .m4a, .m4b, .mp4, .m4v, or .mov file with Opus or Vorbis in any of its sound tracks.
  In any other such file the first sound track decides: AAC, Apple Lossless, and MP3 stay as they are, and other sound, such as AC-3, DTS, AMR, FLAC, or PCM, is converted.
- MP3 sound that such a file names by MPEG-4's own number, as ffmpeg writes an .mp4, stays as it is: Apple's software finds no sound under that name, so the book's copy, not your file, gets QuickTime's name for it.
  MP1 and MP2 sound named so is converted.
- Apple's audio code never opens a file with Ogg, Opus, or Vorbis sound inside TextMouth, whatever its name, not even for its tags: TextMouth reads them from the file's own bytes, and names the book for the file when they can't be read.
- An audio file whose header claims an absurd length, past a year, or an absurd sample rate is refused rather than crashing the import.

### Lossy audio
<!-- id: lossy-audio; keys: AAC, Apple Lossless, bit rate, ALAC, kbit/s, lossless; src: TextMouth/Services/ImportAudioConverter.swift -->

- Lossy audio becomes AAC at about its own bit rate: it stays near its size, but a second lossy encoding can lose a little.
- The rate is the next standard AAC rate at or above the source's average (64 to 192 kbit/s for stereo, half that for mono).
- Lossless audio that TextMouth converts (PCM in CAF, AIFC, AU, or Wave64; Apple Lossless or FLAC in CAF; Ogg FLAC) becomes Apple Lossless at its own bit depth (16, 24, or 32 bits, a source of 17 to 24 bits being written at 24) and loses nothing.
  A 20-bit CAF or Apple Lossless file imports, written at 24 bits.
- Plain WAV, AIFF, and FLAC files are not converted at all.

### Channels
<!-- id: converted-audio-channels; keys: stereo mix, downmix, 5.1, centre channel, quieter, channel layout; src: TextMouth/Services/ImportAudioConverter.swift -->

- TextMouth writes at most two channels, so audio of more than two channels is mixed to stereo as it is converted, with Apple's standard mix: the centre channel, where speech usually is, keeps its place in both ears.
- Such a book plays about 11 to 14 dB quieter than a stereo book: 11 when the source is linear PCM and 14 when it is AC-3.
- A file of three to eight channels that does not say which is which is mixed as if they came in the usual order: left, right, centre, then the others.
  With more than eight there is no usual order, and the Mac refuses the file.

### Ogg audio
<!-- id: ogg-audio; keys: Vorbis, Opus, Ogg FLAC, Skeleton, OggHeaderReader, macOS 15.4, hang; src: TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/ViewModels/ReaderViewModel+OggConversion.swift -->

- TextMouth converts Ogg files holding Vorbis, Opus or FLAC on macOS 15.4 and later.
- It never plays Ogg itself, since macOS's Vorbis decoder can lock up while playing.
- It does not ask macOS's audio to open an Ogg file for anything else either: it reads the file's title, artist, album, genre, year, and length from the file's own bytes with code of its own, and only afconvert, run as a separate process that TextMouth watches, decodes it.
- An Ogg file that claims to last more than a year is refused as unreadable.
- A file cut from a longer stream, as a live broadcast joined part way through is, reports the length it holds, not the length counted from the start of the broadcast.
- A file that carries an Ogg Skeleton track beside its audio is read for its audio and imports like any other.

### Every other converted format
<!-- id: every-other-converted-format; keys: afinfo, afconvert, WatchedProcess, unreadable, claimed length; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift -->

- Every other converted format is read by Apple's afinfo tool, which says what the file holds, and then converted by afconvert, each run as a separate process that TextMouth watches (see [Helper programs](helper-programs.md)).
- A file of one of them that claims to last more than a year, or a length that its size cannot hold, is refused as unreadable.
- A Mac that can't read or convert a format refuses a file of it by name when it is imported, and nothing is added.
- A file that is valid, but whose samples are 64-bit integers or another form no decoder reads, is refused with that form and what to convert it to, not as damaged (see [Import progress and errors](import-progress-and-errors.md#audio-whose-samples-textmouth-cant-decode)).

### Converted audio on the iPhone
<!-- id: converted-audio-on-iphone; keys: iPhone, Ogg, Opus, AC-3, AMR, CAF, Add it on your Mac, same book; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Parsers/CAFMarkerReader.swift, TextMouth/Parsers/AIFFMarkerReader.swift, TextMouth/Phone/PhoneImportWording.swift -->

- The iPhone converts every format above too, and each file becomes the same book as on the Mac: the same title and author, the same chapters, and an .m4a of the same kind.
- An iPhone can start no separate program, so the converter built into the app does the work: the one that reads [the formats only ffmpeg reads](#formats-only-ffmpeg-reads).
  No Ogg, Vorbis, or Opus sound is ever handed to the iPhone's own decoders.
- The time and memory limits of that converter hold here too (see [On the iPhone](#on-the-iphone)).
- A file that is damaged is refused in the converter's words, such as "TextMouth can't read “NAME” as CAF.
  It may be damaged, or named for another format."
  A file that holds no audio at all says "The audio file NAME could not be read for converting.", as on the Mac.
- The iPhone reads CAF recordings of AAC-LD with 512 frames per packet and plain AAC-ELD with 480 or 512.
  The rates it reads are 22,050, 24,000, 32,000, 44,100 and 48,000 Hz.
  Add the book on your Mac if it uses 480-frame AAC-LD, AAC-ELD with spectral band replication (SBR), or a program config element to name the channels.
- A CAF or AIFC file whose sound is in a rare kind that only Apple's converter reads is refused with "TextMouth can't convert the sound of “NAME”: it is in a kind of audio it does not read.
  Add it on your Mac, then send the book here."
- What differs from the Mac's file:
  - Opus sound in a CAF file is written at 48,000 Hz, where the Mac writes it at the rate the CAF names, often 24,000 Hz.
  - Sound of more than two channels is mixed to stereo by TextMouth's own mix, not Apple's, so its loudness can differ from the Mac's.
    With more than eight channels that the file does not name, each is heard in both ears.
  - An AC-3, MP2, or AMR file does not state its length, so the iPhone estimates it before converting, and the AAC bit rate can be one step from the Mac's.
- The iPhone converts the same .m4a, .m4b, .mp4, .m4v, and .mov files as the Mac (see [What a file holds decides](#what-a-file-holds-decides)), with three differences:
  - Any kind its converter doesn't read stays as it is on the iPhone.
  - MP2 sound in one is converted on the iPhone however the file names it.
    The Mac converts it or refuses the file, by how the file names the sound.
  - Vorbis in one, which few programs write, is converted on the iPhone alone: the Mac's converter can't take it out.
- A book already in the library whose file holds Ogg, Opus, or Vorbis is converted when you first play it, on the Mac and the iPhone (see [Audio that must be converted before it plays](reader-speech-problems.md#audio-that-must-be-converted-before-it-plays)).

## True Audio, WavPack, and Monkey's Audio
<!-- id: true-audio-wavpack-monkeys-audio; keys: TTA, .tta, WavPack, .wv, .wvc, Monkey's Audio, .ape, hybrid; src: TextMouth/Services/OwnAudioConverter.swift, TextMouth/Parsers/OwnAudio/OwnAudioFormat.swift, TextMouth/Parsers/OwnAudio/OwnAudioSource.swift, TextMouth/Parsers/OwnAudio/OwnAudioTags.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Services/FileImportService+IndexFiles.swift, TextMouth/Models/ImportProgressWording.swift; status: incomplete; issues: DR31 -->

- TextMouth decodes True Audio (.tta), WavPack (.wv), and Monkey's Audio (.ape, version 3.99 and later) with readers of its own, inside the app, so no program has to be installed for them.
- Each file becomes an .m4a file in the book's package, as the other converted audio does (see above), and holds the source's samples exactly.
  It is Apple Lossless at the source's bit depth, as for other lossless audio.
  A source of 17 to 20 bits is written at 24 bits, which holds every sample, and floating-point audio at 24 bits.
- A file is known by what it holds, not its name, so a TTA file named .mp3 is read as TTA.
- A hybrid WavPack recording gives you Apple Lossless when its .wv and its correction file have the same name, as in Part 1.wv and Part 1.wvc, and are in the same folder.
  On the iPhone, choose both files together, send them together from another app or import their folder or ZIP.
  On the Mac, you can open the .wv alone or choose both together.
  If you choose only the .wvc on either device, TextMouth asks you to choose the matching .wv with it.
  TextMouth copies the correction with the recording and keeps both when Keep originals of converted audio is on.
  A lossy .wv alone becomes AAC.
  The iPhone names the correction you can choose if you have it.
  Some recordings have none.
  - A correction file that is damaged or belongs to another recording fails the import with "The correction file NAME.wvc is damaged or belongs to another recording, so NAME.wv could not be converted."
- Audio of more than two channels is mixed to stereo, as the other converted audio is, on both apps however many there are.
- The tags are written into the .m4a: APEv2, ID3v2, and ID3v1, as the file holds them, and the book is named by them.
  The narrator, series, and number in the series are written too, where other audiobook apps look for them.
  With a series name, TextMouth writes a whole number from 1 to 32,767 into the .m4a.
  A number such as 2.5 or 1-3 stays in the library and is left out of the file.
- A cue sheet kept in a file's APEv2 Cuesheet tag, as WavPack's and Monkey's Audio's encoders write one, gives the book its chapters, a heading for each track of the sheet's first file that begins before the audio ends.
- A file a reader refuses fails the import with a sentence that says why:
  - "TextMouth can't read the audio file NAME because it is locked with a password." for a True Audio file with a password;
  - "… because it was made by a WavPack older than version 4, from before 2004."
  - "… because it was made by a Monkey's Audio older than version 3.99, from before 2004."
  - "… because it holds DSD audio, which TextMouth does not read." for WavPack;
  - "… because its channels, bit depth, sample rate, or compression level are outside what TextMouth reads." for Monkey's Audio, and shorter words for the other two;
  - "The audio file NAME ends before its audio does, so it could not be converted.";
  - "The audio file NAME is damaged, so it could not be converted." for a checksum that fails or a value no encoder writes.
- A file that claims to last more than a year is refused as damaged.
- The iPhone imports these formats too, with the same readers, built into the app, and each file becomes the same book as on the Mac.
  An Ogg file named .tta is still refused with its true sentence, as Ogg, and a file of no format named so fails as unreadable.
  While one converts, the app's memory is watched as FFmpeg's is (see below), and a file that needs more is stopped with "Converting NAME was stopped because the app's memory grew by more than N MB while it ran."

## Formats only ffmpeg reads
<!-- id: formats-only-ffmpeg-reads; keys: FFmpeg, WMA, Speex, Musepack, WebM, Matroska, converter; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Services/FFmpegReport.swift, TextMouth/Models/FFmpegImportWording.swift, TextMouthFFmpeg/Session/session.c -->

- TextMouth converts, as it is imported, the audio of these formats, which macOS cannot read, with the converter it carries inside the app, so nothing needs installing:
  - Windows Media Audio (.wma, .asf), and the sound of Windows Media video (.wmv);
  - Speex (.spx), also in an Ogg file named .ogg;
  - Musepack (.mpc and .mp+);
  - WebM and Matroska (.webm, .weba, .mka), and the sound of Matroska video (.mkv);
  - the sound of AVI (.avi) and Flash video (.flv);
  - RealAudio and RealMedia (.ra, .rm, .rmvb).
- The converter is built from FFmpeg, and an ffmpeg installed on the Mac, Homebrew's or any other, is not used for these.
  Musepack's rare .mpp is no longer named, since Microsoft Project uses that extension too, but a Musepack file named so is still told by its bytes.
  For Musepack version 8, TextMouth counts the sound at the end even when it fills only part of a packet.
- Each file becomes an .m4a file in the book's package, as the other converted audio does (see above): lossless audio becomes Apple Lossless, and any other audio, AAC included, becomes AAC at about its own bit rate, mixed to stereo when it has more channels.
- The file's chapters and tags come along, including the narrator and series.
  With a series name, TextMouth keeps a whole number in the series from 1 to 32,767.
  TextMouth takes the default sound track it can play, or the first it can play, and leaves out the picture and cover art.
  An AVI, Matroska or WebM film keeps its sound and length even when each 24-bit sample takes four bytes.
  A file with no sound stream is refused with "“NAME” holds no sound to import."
- A file whose bytes are not of the format its name says is refused with this sentence: "TextMouth can't read “NAME” as WMA.
  It may be damaged, or named for another format."
- A file whose sound the converter does not decode is refused with "TextMouth can't convert the sound of “NAME”: it is in a kind of audio it does not read."
- Sound that changes its rate or its channels partway through, as joined recordings do, is converted to the form the file begins with.
  Only a change by more than TextMouth can follow is refused, with "TextMouth can't convert “NAME”: its sound changes rate or channels partway through, by more than it can follow."
- A file that makes the converter stop is refused with "TextMouth's converter stopped unexpectedly while reading “NAME”.
  The file may be damaged."
  Before reading the file, the Mac's converter [shuts off access to other files and the network](helper-programs.md#textmouths-own-converter-for-audio-macos-cannot-read).
- Copy-protected Windows Media files (including PlayReady's) are refused with "TextMouth cannot open copy-protected files." before the converter runs.
  The same goes for a Matroska or WebM file whose sound tracks are all encrypted, even when the file lists them after the sound.
  TextMouth gives the same message when a RealMedia file marks all its sound tracks as encrypted.
  When a Matroska, WebM or RealMedia file has encrypted sound tracks and others that aren't, TextMouth chooses among the others.
- A damaged copy of TextMouth that has lost its converter refuses the file with "TextMouth can't convert WMA files because its converter is missing from the app.
  Install TextMouth again, then import the file again."
- A folder, ZIP, or playlist of tracks leaves out a file that only the converter reads and that can't be converted, rather than refuse the whole book, and the notice names it.
  - A file left out because the converter is missing: "TextMouth left out “Trailer.avi”, which needs TextMouth's converter, missing from the app."
    The advice follows, ending "then import the book again."
  - A file named for one of these formats whose bytes are of none: "TextMouth left out “Report.spx”, which holds no sound it can read."
  - Up to five files are named, then "and N more".
  - The book is refused only when no other track is left.
- A feed's episode in one of these formats still fails, as it did before.

### Sound that is damaged or too large
<!-- id: ffmpeg-damaged-sound; keys: silence, partly decoded, frame too large, damaged stretch, FU03; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/FFmpegContainer.swift, TextMouth/Models/FFmpegImportWording.swift, TextMouthFFmpeg/Session/session.c -->

- A file whose sound is partly refused by the decoder imports, with the damaged stretch kept as silence, and the import says so: "Part of “Lecture.wma” could not be decoded and is kept as silence.".
  For several files it says "Part of 2 files, “a.wma” and “b.wma”, could not be decoded and is kept as silence."
  In a Windows Media recording, TextMouth also keeps a pause as silence and gives that warning when the recording's times and the sound both show a gap longer than 0.2 seconds.
  Damage inside a piece that the decoder took leaves no silence, and it then says "Part of “Lecture.wma” could not be decoded."
  It says so, too, when the converted recording it accepts is more than 0.2 seconds short of the stated length of the sound.
  When it gives that warning, TextMouth keeps [the original](adding-books.md#the-original-file-after-an-import) where it is the only copy of that sound.
  An estimate from the file's size gives no such warning.
  In a film that gives only the length of the picture, TextMouth checks the recording against the sound alone if the picture continues to the end.
  When a Matroska recording starts late, its book and its chapter times start with the sound.
  The first heading keeps the title of the chapter playing when the sound begins.
- A file with a piece of sound too large for TextMouth to decode, as no good file has, is refused with "TextMouth can't convert “NAME”: part of its sound is in one piece too large to decode."
- For a file with no length the converter can use, it allows up to 50 times the file's size, or 64 MB if that is more.
  Before it starts, it checks for that much free space and 512 MB more.
  [Helper programs](helper-programs.md) lists what else stops the converter.

### On the iPhone
<!-- id: ffmpeg-formats-on-iphone; keys: iPhone, FFmpeg, WMA, Matroska, memory, background, switching apps, Ogg; src: TextMouth/Platform/iOS/Services/FFmpegInProcessRun.swift, TextMouth/Services/InProcessEngine.swift, TextMouth/Services/RunningClock.swift, TextMouth/Phone/PhoneImportRefusal+App.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Models/FFmpegImportWording.swift -->

- The iPhone imports every format above, with the same converter, built into the app, and each file becomes the same book as on the Mac: WMA and WMV, Matroska and WebM, AVI, Flash video, RealMedia, Speex, and Musepack.
- The iPhone checks for [copy protection](#formats-only-ffmpeg-reads) before it starts converting any of the files.
- The converter's time limits count only the time TextMouth is running.
  Switching to another app in the middle of an import no longer stops it for taking too long.
- The converter also watches the app's memory, so that iOS never ends TextMouth in the middle of a book.
  It keeps 512 MB free, or half of what was free when the conversion began, if that is less, and otherwise stops with one of these:
  - "Converting NAME was stopped because the app's memory grew by more than N MB while it ran."
  - "Converting NAME was stopped because the iPhone had only N MB of memory free when it began, and TextMouth keeps half of that free."
- A conversion stuck beyond its time is given up with "TextMouth stopped the audio conversion because it ran longer than 62 seconds, and won't try again until TextMouth is closed and opened again.", with the seconds it ran.
  Until TextMouth is closed and opened again, every conversion says "TextMouth stopped the audio conversion earlier because it took too long, and won't try again until TextMouth is closed and opened again."
- The same converter reads Ogg and the audio the Mac converts with Apple's converter (see [Converted audio on the iPhone](#converted-audio-on-the-iphone)).
- A folder, ZIP, or playlist with a file named for these formats whose bytes are of none leaves it out, as on the Mac.

## Chapter lists in Nero format
<!-- id: chapter-lists-nero-format; keys: Nero chapters, chpl, M4B chapters, untitled chapter; src: TextMouth/Parsers/NeroChapterReader.swift, TextMouth/Parsers/QuickTimeChapterTrack.swift -->

- An M4B, M4A, MP4, M4V, or MOV file whose only chapter list is a Nero list (some audiobook tools write only that) has its chapters as headings, an untitled one called "Chapter" and its number.
- When the import converts such a file, for sound that TextMouth doesn't play, its chapters are kept: those of its QuickTime chapter track, or, without one, its Nero list's.

## Chapters from markers, cue sheets, and label files
<!-- id: chapters-markers-cue-sheets-labels; keys: CUE sheet, .cue, WAV markers, BWF, AIFF markers, Ogg CHAPTER comments, Audacity labels, CD rip; src: TextMouth/Parsers/FileChapterReaders.swift, TextMouth/Parsers/CueSheet.swift, TextMouth/Parsers/CueSheetArrangement.swift, TextMouth/Parsers/AudacityLabels.swift, TextMouth/Parsers/AudioMarkerList.swift, TextMouth/Parsers/CueSheetWording.swift -->

- A single audio file's chapters become its headings from the place its kind keeps them:
  - a WAV file's cue points and labels (a Broadcast Wave file's too) and an AIFF file's markers;
  - a FLAC file's CUESHEET block, or a cue sheet kept as text in its CUESHEET comment, when the file has no CHAPTER comments;
  - the CHAPTERnnn comments of an Ogg file, and the markers of a CAF file, which are kept in the .m4a that the import converts the file to (see below).
- A marker with no name is called "Chapter" and its number.
- The sound before the first marker, when it is not at the start, is a heading of its own, named for the book.
- A file whose list makes only one heading keeps the book's title, not "Track 1" or "Chapter 1".
- A WAV or AIFF file whose only marker is at 0 seconds has no chapters.
- A converted file's chapters are written into its .m4a as its chapter track without re-encoding the sound.
  If that fails, the book is imported without chapters, and the debug log says so with AUDIO_CHAPTERS_NOT_KEPT.
- A CUE sheet (.cue) lists where each track of a CD rip, or a one-file audiobook, begins in the audio files it names.
  - TextMouth reads the FILE, TRACK, TITLE, PERFORMER, and INDEX 01 lines (INDEX 00 is ignored: the gap before a track plays as the end of the track before).
  - Each track is a heading, titled "Track" and its number when the sheet gives it no title, or its title, a comma, "by", and its performer when its performer is not the book's author, as in "Moonlight, by Ada Okafor".
  - The sheet's title and performer become the book's title and author.
  - A sheet may be UTF-8 (with or without a byte-order mark), UTF-16, or Windows-1252 or Latin-1, and up to 1 MiB.
  - A sheet uses only audio in or below its folder.
    For a missing, outside or non-audio file, TextMouth tries audio beside the sheet with the same name and another extension.
    For a single FILE line it also tries the sheet's own name.
    If a file is still missing or outside the folder, the Mac skips it and the iPhone [refuses the selected sheet](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone).
- An Audacity label file, a .txt file of labels and nothing else, beside a folder's audio gives that audio its headings, one for each label, in the order of their starts.
  - It belongs to the audio file with its name, or to the only audio file beside it.
  - A label with no text is called "Label" and its number.
  - A .txt file chosen on its own still imports as a text book, and a ZIP holding one still imports as a batch of books.
- How a sheet or label file arrives is in [Adding playlists, CUE sheets, and audio to convert](adding-audio.md#cue-sheets-and-label-files).
- A file that TextMouth's own converter reads keeps its own chapters (see [Formats only ffmpeg reads](#formats-only-ffmpeg-reads)).
- In a folder or ZIP, if a sheet's times run past the audio, the tracks import without its headings and a notice says why.
  The same applies to a label file in a folder.

## M3U and M3U8 playlists
<!-- id: m3u-m3u8-playlists; keys: .m3u, .m3u8, playlist, track order; src: TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/PlaylistImportWording.swift -->

- An M3U or M3U8 playlist (.m3u, .m3u8) makes one audiobook with a heading for each file in playlist order.
  On the iPhone, [choose the files with the playlist](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone).

## A ZIP of audio tracks
<!-- id: zip-audio-tracks; keys: manifest.json, Finder Compress, track titles, groups, pauses, ZIP; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/FileImportService.swift -->

- A ZIP of audio tracks becomes one book with a heading for each track.
- A manifest.json in the ZIP, at its top level or inside the one folder that holds everything, as Finder's Compress command makes it, can name the book, its author, its series and its narrator.
  It can also put the tracks in your order with titles of their own, group them under headings, and set the pauses between them.
- An import whose manifest has a mistake stops and says what is wrong and where (see [The audiobook manifest](audiobook-manifest.md)).
- A spreadsheet in the ZIP can give the order and the titles instead (see [A spreadsheet as a track list](audiobook-manifest.md#a-spreadsheet-as-a-track-list)).

## A DAISY audio book in a ZIP
<!-- id: daisy-audio-book-zip; keys: DAISY audio, SMIL, narration, heading levels, talking book, chapter names, D2; src: TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/DAISYParser+SMILParser.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/Parsers/ChapterNameRules.swift, TextMouth/Services/ChapterNaming.swift, TextMouth/Services/FileImportService+ChapterNaming.swift -->

- A DAISY audio book in a ZIP, or unpacked in a folder, becomes one audiobook whose sections are its headings.
- When the book marks the [printed pages](reads-pages-and-limits.md#pages-in-daisy-books), you can jump to a page in the recording by its number.
- A section plays all of its heading's narration, even where it runs on into other audio files.
- Words that the book times to its recording come with it as its transcript, since 0.6.14, and [your own voice can read them](reads-transcripts-and-feeds.md#narrator-or-text), as it reads [what the narrator left out](reads-transcripts-and-feeds.md#what-the-narrator-left-out).
  The navigation's headings alone are no transcript.
- Audio files whose names differ only in capitals are all kept, and a time that names no place in a recording counts as its start.
- Each section keeps the level of its heading, so a chapter under a part is a level below it in the Headings list.
- A heading the book gives only as spoken words, with no written name, is called "Section" and its place among the headings, such as "Section 3".
- A part whose first chapter starts at the very same place, such as "Part One" right before "Chapter One", stays in the list: it comes just before the chapter, and choosing either plays from the chapter's start.
- TextMouth keeps the narrator's first words at each heading, and nothing plays or shows them.
- A chapter named only with a placeholder is named from its audio as the book is imported, on the Mac and on the iPhone.
  - A placeholder is a name that is empty, a number, or a label and a number, such as "3", "Chapter 3", "Kapitel 1", or the "Section 3" above in the language of your interface.
    The labels are English's always, those of the book's own language when it is German, Spanish, French, Italian, Dutch, or Portuguese, and the interface's own.
  - TextMouth listens to 3 to 10 seconds of the chapter's audio, where its heading is spoken.
    It plays nothing aloud and downloads nothing.
  - It names only when the speech model for the language the book says it is in is already installed on the Mac or iPhone (see [Transcribing an audiobook](transcribing.md#naming-chapters-at-import)).
    A book that says no language is not named.
  - The name is the shortest run of the first sentences, of at most 12 words, that says more than a number, such as "The Storm".
    When the first sentences say no more than the number, or run past 12 words, the book's own name stays.
  - A Roman numeral alone, such as "IV", is a placeholder only beside the numerals before or after it in the book's list; a lone "C" or "Liv" is a name.
    A number in words alone ("Seven"), a year, a date, a time, and "No One" are names too, and stay.
  - A book whose audio TextMouth converts as it imports, such as MP2, Ogg, or AC-3, is named after the conversion, and a chapter that can't be heard keeps its name.
  - When the recognizer gives no answer for a chapter in 30 seconds, TextMouth stops naming and keeps the names it has heard.
    That limit is a choice, not a measure: the slowest chapter measured took under a second.
  - The book's own name is kept beside the heard one (see [The audiobook manifest](audiobook-manifest.md#the-older-keys)).
  - When there is no model, no language, or nothing to name, the import says nothing about it, and only the import log has a line.
  - A book marked only "English", with no country, is heard in whichever English the system picks.
- The Mac's overlay and the iPhone's import card say "naming its chapters from the audio: 12 of 40 chapters" (see [Import progress and errors](import-progress-and-errors.md)).
  When the import ends, VoiceOver hears, for example, "Named 15 of 17 chapters from the audio."
- Cancel while the chapters are named keeps the book, with its own chapter names, and none of the names heard.
  VoiceOver then says that the naming was cancelled and that the book keeps its own chapter names.
  During the [copy of the audio tracks](import-progress-and-errors.md#cancel-and-speaking-the-overlay), Cancel stops the import.
- On the iPhone, the naming also stops when TextMouth leaves the screen, because the phone was locked or another app came to the front.
  The book is still imported, with its own chapter names and none of the names heard, and VoiceOver tells you why naming stopped when you return to TextMouth.
  The naming does not start again when you come back to TextMouth.
- A book imported before naming existed, or whose naming stopped, can be named later, and the book's own names can be put back ([in Book Settings](book-information.md#a-talking-books-chapter-names)).
- A DAISY audiobook imported by an earlier version keeps one stretch of audio per section until it is imported again.
