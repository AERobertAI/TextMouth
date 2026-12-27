# Imports: RAR archives
<!-- id: imports-rar; keys: FMT58, RAR, .rar, .cbr, comic, rardecode, rars; src: TextMouth/Archives/RAR/RARArchive.swift, TextMouth/Archives/ArchiveStandIn.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
TextMouth reads RAR archives and .cbr comics, with passwords, on the Mac and on the iPhone, in Swift of its own (FMT58).
It is ported from other authors' readers (see [Third-party code](../../developer/third-party-code.md)), and no RAR program is run.
Its tests are in [Tests of the RAR reader](../../developer/testing-rar.md).

## The decode seam and the versions
<!-- id: rar-decode-seam; keys: RARBitReader, RARHuffman, RARWindow, RARUnpacker, unpack version, RAR 2.9, solid; src: TextMouth/Archives/RAR/RARBitReader.swift, TextMouth/Archives/RAR/RARHuffman.swift, TextMouth/Archives/RAR/RARWindow.swift, TextMouth/Archives/RAR/RARDecoder.swift, TextMouth/Archives/RAR/RARUnpacker.swift, TextMouth/Archives/RAR/RAR5Decoder.swift, TextMouth/Archives/RAR/Legacy/RAR15Decoder.swift, TextMouth/Archives/RAR/Legacy/RAR20Decoder.swift, TextMouth/Archives/RAR/Legacy/RAR29Decoder.swift -->

Every version's decoder is built on the same five types:
- `RARBitReader` reads bits for every decoder, with or without a bit limit (the limit is RAR 5's block end);
- `RARHuffman` builds a canonical table from code lengths, and a table made from hostile lengths still reads without trapping;
- `RARWindow` is the sliding dictionary and the queue of filters over its output;
- `RARDecoder` is the protocol one version's decoder meets, and `RARDecoderVersion` names the version a member's header asks for;
- `RARUnpacker` drives one decoder over one window and passes the bytes on in order.
  A member of unknown size that reaches its limit may still end with filters that produce no more bytes.

One unpacker serves one solid run: the tables and the dictionary carry from a member to the next, so a solid member is decoded to its end even when it is skipped.
The decoders are `RAR15Decoder` (RAR 1.5), `RAR20Decoder` (2.0 and 2.6, with its sound mode), `RAR29Decoder` (RAR 3 and 4, with PPMd and the virtual machine), and `RAR5Decoder` (RAR 5 and 7).
Unpack version 36 is refused, as rardecode refuses it.
Each decoder asks the import's cancellation once a block, loop turn, or input piece, never a byte, so a stream of blocks that decode to nothing can be stopped; a cancel is never reported as damage.
A failed solid run is recorded (`RARArchive.failedRun`), so each later member of it is refused without decoding the run again.
A copy cut at the window's end is finished after the wrap, and when a member ends inside its last match the next solid member reads the overrun from the window.

## PPMd, the virtual machine, and filters
<!-- id: rar-ppmd-vm-filters; keys: PPMd, RARVM, RAR3Filter, RARVMBudget, command limit, E8, delta, ARM; src: TextMouth/Archives/PPMd/PPMdModel.swift, TextMouth/Archives/PPMd/PPMdAllocator.swift, TextMouth/Archives/RAR/Legacy/RARVM.swift, TextMouth/Archives/RAR/Legacy/RAR3Filter.swift, TextMouth/Archives/RAR/Legacy/RAR29Decoder.swift, TextMouth/Archives/RAR/RARDecoder.swift -->

- RAR 3 and 4's text compression is PPMd variant H (`PPMdModel`, with its own allocator).
- RAR 3 and 4 filters are programs for a virtual machine.
  The six standard programs (E8, E8E9, Itanium, delta, RGB, audio) run as Swift (`RAR3Filter`), and any other program runs in `RARVM`, which bounds memory and commands.
- Caps against hostile archives:
  - one run of a program may execute 25,000,000 commands (`RARVM.commandLimit`);
  - one `RARVMBudget` bounds all the runs of the whole archive, which `RARArchive` shares among its decoders: one full run to start, plus 512 commands (`commandsPerByte`) for each byte the archive really unpacks, since a stream may queue thousands of runs and an archive thousands of members;
  - the programs a stream holds come to at most 256 KB of code (`RAR29Decoder.maxHeldProgramCode`, past which `tooLarge(.filters)`), and 1,024 programs;
  - at most `maxQueuedFilters` (8,192) filters wait in the window, and at most `maxFiltersPerStretch` (16) are applied over one stretch of output (`tooLarge(.filters)`);
  - the global data of all waiting RAR 3 programs together may take another dictionary window at most, up to 4 MB, and standard filters keep none of it;
  - a RAR 5 filter covers at most 4 MB (`RAR5Decoder.maxFilterLength`, libarchive's cap), since its stretch is held whole beside the window and a delta filter copies it;
  - a program a stream forgets still counts toward that code while a queued filter may hold it (`machineProgramCode`, counted from the run's start), so forgetting and defining again cannot parse gigabytes.
- RAR 5 and 7 filters (delta, E8, E8E9, ARM) are Swift too; the ones more than one version uses are in `RARDecoder.swift`.
- A damaged filter is `damaged(.filter)`, never the member's end.

## Container, passwords, and volumes
<!-- id: rar-container-crypto-volumes; keys: RARKeys, ArchiveVolume, RARPackedInput, BLAKE2sp, CRC32, .r00, encrypted headers, key budget; src: TextMouth/Archives/RAR/RARArchive.swift, TextMouth/Archives/RAR/RARHeaders4.swift, TextMouth/Archives/RAR/RARHeaders5.swift, TextMouth/Archives/RAR/RARMember.swift, TextMouth/Archives/RAR/RARCrypto.swift, TextMouth/Archives/RAR/RARChecksum.swift, TextMouth/Archives/RAR/RARVolume.swift, TextMouth/Archives/RAR/RARVolumeNames.swift, TextMouth/Archives/RAR/RARError.swift -->

- `RARArchive` finds the signature (a self-extracting archive has it behind a program), walks the headers of RAR 1.5 to 4 (`RARHeaders4`) and RAR 5 (`RARHeaders5`), and joins a member's pieces across volumes.
  A member is checked against its CRC32 or BLAKE2sp.
- Volumes are named `.part1.rar`, `.part01.rar`, or `.rar` with `.r00`, `.r01` (`RARVolumeNames`), and volumes chosen together are one archive.
  Names alone only group the files: `RARArchive.laterFiles` are the volumes it was read from, and any other file of the group is imported by itself afterwards (`LibraryViewModel.importZipAsync`).
  On the iPhone, `PhoneSentFiles.volumeSelection` restores a resent volume's name in the scratch folder when its earlier copy is still in the Inbox with a partner.
  A complete set with its own numbered names takes precedence, and the record of files read always uses the actual Inbox names.
  For numbered files without `.part`, the phone checks the archive headers off the main thread, after copying or on Try Again in the Inbox.
  Try Again can also use a resent numbered part if its own header confirms its place and the listener left the earlier copy unselected.
  Only later parts with matching headers take temporary `.r00`, `.r01` names beside the first, so the shared import still accounts for each one.
  RAR 5 omits the number on a first or sole volume, so `RARHeaders5` returns zero for it and the reader refuses it as a continuation.
  A later volume is never an archive of its own: RAR 5 numbers it, and RAR 3 marks the first (`RARHeaders4`).
  When a RAR 4 file has no end block, only a volume set looks for a file beside it, and a whole archive or a new first volume cannot continue that set.
  A volume's file is open only while it is read, so a thousand volumes hold no thousand files.
  A missing volume is `missingVolumeNamed`, or `missingVolume` when the names don't match the volumes' order, so that none can be named (`RARFileVolumes.missingName`).
- A RAR 5 member's packed bytes stream from its volumes through `RARPackedInput`, so a large member is never held whole.
  RAR 1.5 to 4 decoders read their member whole, so its packed size counts against the memory limit (below).
- Passwords: AES keys come from `RARKeys`, for RAR 3 and 4 and for RAR 5, with headers encrypted or only files.
  A password is cut to 128 characters.
  One archive's keys may cost at most `2^26` hash rounds in all (`standardRoundBudget`), so an archive that names a new salt for each of 100,000 members is refused with `tooLarge(.keyDerivations)` and does not hash for hours.
  Derived keys are wiped when the archive's keys are freed, a courtesy and not a guarantee.
- RAR 5 holds a password check value, so a wrong password is `wrongPassword`; RAR 3 and 4 hold none, so a failed checksum is `wrongPasswordOrDamaged`.

## Limits
<!-- id: rar-limits; keys: ArchiveReaderLimits, window cap, 1 GB, 256 MB, dictionary, RAR 7, large dictionary; src: TextMouth/Archives/RAR/RARArchive.swift, TextMouth/Archives/RAR/RARHeaders5.swift, TextMouth/Archives/RAR/RAR5Decoder.swift -->

- `ArchiveReaderLimits.standard`, which the 7z reader uses too: a dictionary window of at most 1 GB on the Mac and 256 MB on the iPhone, 100,000 members, and 1,000 volumes.
  A member that asks for a bigger window is `tooLarge(.dictionary)`.
  The window also bounds the packed bytes a decoder that reads its member whole may hold.
  A window takes its memory as it is written: it doubles up to 32 MB, then takes its whole size at once (`ArchiveWindowGrowth`, which the Zstandard window shares), so a header that declares 1 GB costs nothing until the stream writes it and a growth never holds more than the size plus 32 MB.
- Every name of a listing together is at most 32 MB (`ArchiveReaderLimits.largestNames`, which tar shares): past it the listing is `tooLarge(.names)`.
- RAR 7 is RAR 5's format with a bigger dictionary: the container reads, and `RAR5Decoder` has RAR 7's distance symbols.
  That codec is untested against a real RAR 7 archive, and a RAR 7 dictionary past the caps is refused, so an archive packed with a 2 GB dictionary does not open on either platform.

## In the app: the stand-in
<!-- id: rar-stand-in; keys: ArchiveStandIn, RecentStandIn, standingInFor, stand-in, .cbr, RARWording; src: TextMouth/Archives/ArchiveOutput.swift, TextMouth/Archives/ArchiveStandIn.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Services/FileImportService.swift -->

A 7z archive (see [Imports: 7z archives](imports-7z.md)) and a tar archive or compressed file (see [Imports: tar archives and compressed files](imports-tar.md)) take this path too: the stand-in, the password question, and the large-archive path are written once against `OwnArchive`.
A tar archive keeps no password, so it is never asked one.
No reader of a ZIP needed code of its own: `ArchiveStandIn` writes a plain ZIP of the RAR archive's files and folders, stored and not compressed, and every ZIP reader (a comic's, a batch import's) reads that.
- `UnlockedSources.openArchive` gives a ZIP reader the stand-in of any file that starts with a RAR signature, whatever its name; `.cbr` is `BookFormat.comic`, and a `.rar` is imported as a ZIP of the same files is (`ArchiveStandIn.Batch`).
- Each file is checked against the archive's CRC32 or BLAKE2sp as it is written.
  A file that fails, or does not unpack, becomes an empty entry with a checksum no empty file has, so each reader refuses it in its own words and none of it is shown.
  What no decoder reads, a wrong or missing password, a missing volume, and a size past the limits refuse the whole archive (`RARWording`).
  An empty file or folder name, or one longer than 65,535 UTF-8 bytes, also refuses it with the same explanation for every format (`ArchiveStandInWording`).
- The stand-in holds at most `0xFFFF0000` bytes and `0xFFFF` entries, since it has no ZIP64.
  The estimate counts the end record and both copies of each name, including the slash that marks a folder.
  It also counts every byte unpacked for it, kept or dropped, against the same limit, so files that each unpack to the limit and then fail cannot go on file after file.
  A batch past that is not refused: it is extracted straight into the library after the Large Archive question (see [Protected and large collections](protected-books.md#protected-and-large-collections)).
  Links are left out.
- The library's file stays the RAR archive, so a protected one stays protected on disk and its checksum is the one the library knows.
- A protected archive of a collection is asked for its password once, before its stand-in is written to a file (see [Protected and large collections](protected-books.md#protected-and-large-collections)).
- A plain archive's stand-in is a temporary file, kept for 60 seconds after its last use and only one at a time (`RecentStandIn`, told apart by path, file number, size, and date), so a comic's names and then its pages unpack it once.
  `FileArchiveOutput(creatingLockedFileAt:)` takes a lock that passes from the writer to `RecentStandIn`.
  At launch `startLibrary` calls `ArchiveStandIn.removeLeftovers` to remove only files no running copy holds.
  ARCHIVE_STAND_IN_REMOVED logs each temporary name and size.
  If Cancel stops the writer, it removes the partial file and leaves no entry in `RecentStandIn`.
  A protected archive's stand-in is made in memory, as a protected ZIP's is.
  A protected comic's whole ZIP, including its directory, must fit within both 512,000,000 bytes and the device's dictionary limit (`ArchiveStandIn.largestInMemory`).
- The import's messages and books name the RAR archive, not its stand-in: the importers take `standingInFor:` with the original URL.
- A RAR archive found inside a ZIP batch is unpacked as a ZIP inside is.

See [Password-protected books](protected-books.md) for the unlock panel, and [Imports](imports.md) for the batch and its limits.
