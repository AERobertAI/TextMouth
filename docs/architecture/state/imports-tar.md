# Imports: tar archives and compressed files
<!-- id: imports-tar; keys: FMT61, FMT62, tar, .tgz, .txz, .tzst, .cbt, Zstandard; src: TextMouth/Parsers/Archives/Tar/TarArchive.swift, TextMouth/Parsers/Archives/OwnArchive.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
TextMouth reads tar archives, tar archives compressed with gzip, bzip2, xz, or Zstandard, single files compressed with one of them, and .cbt comics, on the Mac and on the iPhone, in Swift of its own (FMT61, FMT62).
No tar, gzip, bzip2, xz, or zstd program is run.
Zstandard's decoder is described in [Imports: Zstandard](imports-zstd.md).
Its tests are in [Tests of the tar and Zstandard readers](../../developer/testing-tar.md).

## The reader
<!-- id: tar-reader; keys: TarHeader, TarMember, ustar, pax, GNU, v7, base-256, sparse; src: TextMouth/Parsers/Archives/Tar/TarArchive.swift, TextMouth/Parsers/Archives/Tar/TarHeader.swift, TextMouth/Parsers/Archives/Tar/TarError.swift -->

- `TarArchive` opens an archive by listing its headers, and unpacks a member on request.
  It reads ustar, pax, GNU, and v7 headers: each header's checksum is checked, and sizes may be octal or base-256 (GNU tar's form for sizes past 8 GB).
- Names come from a header's name and prefix fields, from GNU's long-name records (`L` and `K`), and from pax records.
  Of the pax records only `path`, `linkpath`, `size`, and the `GNU.sparse.` keys are read; global headers (`g`) are passed over.
- Links are listed, so that every count includes them, and never followed: no import unpacks one.
- Devices, FIFOs, GNU sparse members (whose bytes are a map and its pieces), a member with no name, and a type this reader does not know are left out of `members` and counted in `skipped`.
  The count goes to the import log as `TAR_MEMBERS_SKIPPED`.
- A plain archive is listed by reading its headers and passing over its members' bytes, and a member is unpacked from its place in the file.
- A compressed archive is solid: it is listed by decoding all of it once, which verifies the compression's own checks and takes a CRC32 of each file's bytes.
  A member is unpacked by decoding again from the start, or from where the last one left off, and is checked against that CRC32, so unpacking members in order costs one more pass.
  A member whose file changed since it was listed is `damaged(.changedMember)`.
- A file compressed alone (`book.epub.gz`, not `books.tar.gz` or `.tgz`) is a `TarArchive` of layout `.singleFile` with one member, named by the file's own name less its compression's extension, and never by the name the stream stores.

## One seam for the compressions
<!-- id: tar-compressed-stream; keys: CompressedStream, StreamCompression, ConcatenatedStream, XZStream, zlib, libbz2, multi-stream, magic; src: TextMouth/Parsers/Archives/Tar/CompressedStream.swift, TextMouth/Parsers/Archives/Tar/XZStream.swift, TextMouth/Parsers/Archives/SevenZip/LZMADecoder.swift, TextMouth/Parsers/Archives/SevenZip/SevenZipFilters.swift -->

- `CompressedStream` gives decoded bytes in pieces of at most 64 KB, and none only at the stream's end, once every check the format keeps has passed.
  `StreamCompression(start:)` tells the compression by a file's first bytes, whatever the file is named; `decoder(of:limits:)` makes the stream.
- gzip is zlib's, through the 7z reader's `SevenZipInflater` opened with gzip framing (a 15-bit window plus 16), which checks the header's fields, the CRC32, and the size.
  bzip2 is the system's libbz2 (`Vendor/CBZip2`), as 7z uses it.
  Both are `ConcatenatedStream`, so a file of several members or streams (as `cat`, `pigz`, and `pbzip2` write) reads as one.
- xz is `XZStream`, TextMouth's own reader of the container: the stream header and footer, each block's header, the index, and padding between streams.
  Its blocks' LZMA2 data and their BCJ and delta filters are the 7z reader's own stages, so one LZMA2 decoder serves both formats.
  Every check kind is verified: none, CRC32, CRC64, and SHA-256.
  A filter with no decoder here (SPARC, PowerPC, and the like) is `unsupported(.method(name))`.
- Zstandard is `ZstandardStream`, around TextMouth's own `ZstdDecoder`, which checks each frame's sizes and checksum.
  A file may hold several frames and skippable frames among them (as pzstd writes); `StreamCompression(start:)` also finds a file that begins with a skippable frame, or an old format's magic number, through `ZstdDecoder.startsStream`.
  Each frame's window is held to `limits.memory` before anything is allocated.
  Its refusals become `TarError`s in `TarError.init(zstandard:)`, and `.tar.zst`, `.tzst`, and `.zst` are named by `TarArchive.compressionExtensions` and `ArchiveBudget.archiveExtensions`.

## Limits and choices
<!-- id: tar-limits-choices; keys: largestStream, largestNames, ArchiveReaderLimits, 9 GB, zero block, same name, trailing bytes, dictionary; src: TextMouth/Parsers/Archives/Tar/TarArchive.swift, TextMouth/Parsers/Archives/Tar/XZStream.swift, TextMouth/Parsers/Archives/RAR/RARArchive.swift, TextMouth/Parsers/Archives/ArchiveBudget.swift -->

- The archive memory caps are `ArchiveReaderLimits.standard`: an xz dictionary or a Zstandard window of at most 1 GB on the Mac and 256 MB on the iPhone, and 100,000 members.
  A dictionary or window over the cap is `tooLarge(.dictionary)`, refused before anything is allocated; a block that declares its own size needs no more than it.
- A compressed stream may decode to at most `TarArchive.largestStream`, 9 GB: the 8 GB an import may extract from archives that hold audio, and 1 GB for headers.
  Past it the archive is `tooLarge(.stream)`; for Zstandard, whose decoder has no cap on decoded size, this limit is the only bound.
- A pax record or GNU long name is at most `largestExtendedHeader`, 2 MB, and every name listed together is at most `largestNames`, 32 MB, which 100,000 members of 335 bytes fill.
  The second limit is there because a compressed archive's headers cost its file almost nothing, and it is the one every reader keeps (`ArchiveReaderLimits.largestNames`).
- Each decoder (gzip, bzip2, xz, Zstandard) asks the import's cancellation as it takes input and in each loop, so blocks or members that decode to nothing can be stopped.
  A compressed archive is still decoded whole at every open, up to the stream limit.
- One zero block ends an archive, though the format says two; what follows is not read.
  An archive may also end at the end of its bytes between members.
- Of two members with the same name, the last is listed, as an archive appended to holds them and as tar takes them.
- Bytes after a compressed stream that begin no member are ignored only after an archive its own zero block ended (`hasUnreadTail`); after anything else they may be a member cut short, and the archive is damaged.
  Zero bytes after the last member are padding.
- Zstandard has no such tail: any byte after its last frame that begins no frame, zeros too, is `damaged(.zstandard)`, as the zstd tool refuses them (a skippable frame there is fine), so `ZstandardStream.hasUnreadTail` stays false.
- A compressed archive is listed by decoding all of it, so a Zstandard archive whose last frame's checksum fails is refused while it is listed and adds nothing to the library.

## In the app
<!-- id: tar-in-the-app; keys: OwnArchive, stand-in, large-archive path, .cbt, importCompressedFile, TarWording, ArchiveBudget, document types; src: TextMouth/Parsers/Archives/OwnArchive.swift, TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Parsers/Archives/ArchiveStandIn.swift, TextMouth/Services/FileImportService.swift, TextMouth/Parsers/Archives/ArchiveBudget.swift, TextMouth/Parsers/RefusedFormatAdvice.swift, TextMouth/Models/Book.swift, TextMouth/Parsers/Archives/Tar/TarError.swift -->

- `TarArchive` conforms to `OwnArchive` beside RAR and 7z, so a tar archive of books or tracks takes their paths.
  Those are the stand-in ZIP, the one question of a collection, and the large-archive path (see [RAR archives](imports-rar.md#in-the-app-the-stand-in) and [Protected and large collections](protected-books.md#protected-and-large-collections)).
  `OwnArchives.kind(ofFileAt:)` answers `.tar` for a file that starts as a compressed stream or a plain tar archive (`TarArchive.startsPlainArchive`), by its bytes.
  A tar archive keeps no password, so it never asks one (`quickestProof` is nil, and `ArchiveStandIn.isProtected` is false).
- `.cbt` is `BookFormat.comic`, read as a `.cbz` is.
- `ArchiveBudget.isArchive(named:)` counts `.tar`, `.tgz`, `.tbz2`, `.tbz`, `.txz`, `.tzst`, and a compressed file whose name before its compression's extension is an archive's (`books.tar.gz`, `books.zip.xz`).
  `baseName(ofArchive:)` drops both extensions of a compressed archive, so a stand-in or an audiobook of tracks is named for the archive less all of its extension.
  A compressed file or a tar archive inside a ZIP batch is unpacked as an archive inside is (`isArchiveOrCompressedFile(named:)`).
- A single compressed file is found by `FileImportService.isCompressedFile` (named so, and starting so) and imported by `importCompressedFile`: unpacked to an extraction directory within the budget.
  It is then imported as the file itself, standing in for the original, and the book is named for the file's own name and extension.
  A file made to stand in for another is never unpacked so, so nothing is unpacked inside itself.
- `TarWording` has the sentences (see [Reads text files](../../user/reads-text-files.md#tar-archives-and-compressed-files)); `TarError.Damage.isInCompression` chooses between the tar and the compressed-file sentence.
  `RefusedFormatAdvice` no longer refuses `.zst` or `.tzst`; a Zstandard refusal's sentences are in [Imports: Zstandard](imports-zstd.md#what-a-listener-hears).
- .tar, .gz, .gzip, .tgz, .bz2, .bz, .tbz2, .tbz, .xz, .txz, .zst, .tzst, and .cbt are document types on both platforms.
  The stored `ProtectionScheme` is untouched: no tar archive is protected.
