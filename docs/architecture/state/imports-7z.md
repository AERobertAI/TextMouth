# Imports: 7z archives
<!-- id: imports-7z; keys: FMT60, 7z, .7z, .cb7, comic, LZMA SDK, SevenZipArchive; src: TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/OwnArchive.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
TextMouth reads 7z archives and .cb7 comics, with passwords, on the Mac and on the iPhone, in Swift of its own (FMT60).
It follows 7-Zip's LZMA SDK (see [Third-party code](../../developer/third-party-code.md)), and no 7-Zip program is run.
Its tests are the `sevenzip` area of `Scripts/test/areas.conf`: the container, the decoders, the samples in `TestData/format-samples/7z`, hostile bytes, and the imports.

## The container and its coders
<!-- id: sevenzip-container-coders; keys: SevenZipHeader, SevenZipFolderReader, folder, coder, packed header, encoded header, CRC32, solid; src: TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/SevenZip/SevenZipHeader.swift, TextMouth/Archives/SevenZip/SevenZipStreams.swift, TextMouth/Archives/SevenZip/SevenZipError.swift -->

- `SevenZipArchive` opens an archive by reading its header and none of the data, and unpacks a member on request.
  A file system error when opening the archive, reading headers or reading packed bytes is `SevenZipError.readFailed`.
  It stops the whole import and can be tried again, while a stream that ends early is still `truncated`.
  A header packed inside another (up to 4 deep) is unpacked first, and a header that is encrypted needs the password to open.
- A folder is a chain of coders over packed streams.
  Each stage pulls from the one before it (`SevenZipStream`), so a folder is decoded as its bytes are asked for and never held whole; a solid folder is decoded once, and a member is skipped by reading past it.
- The coders are LZMA and LZMA2 (`LZMADecoder.swift`), PPMd (`SevenZipPPMd.swift`), Deflate (zlib), BZip2 (the system's libbz2), Zstandard, and Copy.
  The filters are BCJ (x86), BCJ2, ARM, ARM64, and delta (`SevenZipFilters.swift`).
- PPMd's model is the RAR reader's PPMd variant H, made generic over its range decoder (`PPMdRangeDecoder`), so 7z brings only its own range decoder.
- A member is checked against the archive's CRC32; a failure is `checksumMismatch` and nothing of the member is shown.
- The RAR reader also shares how a dictionary grows (`ArchiveWindowGrowth`) and how AES-CBC goes on from piece to piece (`ArchiveCBC`).
  Each archive's reader keeps its own refusals.
- Anything else is `unsupported(.method(name))` for a method named in `unreadMethods` (Deflate64, Brotli, LZ4, and others), `unsupported(.coderLayout)` for coders bound in a way it does not follow, and `unsupported(.formatVersion)` for a version after 0.
  Names are the same in every language (`// l10n: no`).

## The Zstandard coder
<!-- id: sevenzip-zstd-coder; keys: 04F71101, 7-Zip-zstd, SevenZipZstdStream, ZstdDecoder, decodedSize, AES padding, reservedMemory, FMT62; src: TextMouth/Archives/SevenZip/SevenZipStreams.swift, TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/Zstandard/ZstdDecoder.swift, TextMouth/Archives/SevenZip/SevenZipError.swift -->

- Method `04 F7 11 01` is the 7-Zip-zstd fork's (listed in 7-Zip's `DOC/Methods.txt` and read by libarchive's 7-Zip reader); `SevenZipZstdStream` decodes it with TextMouth's own decoder (see [Imports: Zstandard](imports-zstd.md)).
  The coder's properties, the zstd version and level that packed it, are not needed to decode and are not read.
- The decoder is given the coder's declared size (`decodedSize`): no frame's window is larger than the size needs, a byte past it is damage, and the stream ends with the frame that decodes its last byte.
  The rest of that frame is read, and its checksum checked, before the last bytes are given, so a folder's last file is never shown whole when its frame fails its check.
- Nothing after that frame is read, so an encrypted folder works: the zeros that pad its last AES block (`SevenZipAESStream`) are never seen, and a further frame is ignored, as LZMA ignores what follows its size.
  The archive's own CRC32 still guards the member's bytes.
- It reserves `min(cap, size + 128 KB)` of the folder's memory, its window and one block, from what the folder has left; a window past that is `tooLarge(.dictionary)`.
- Refusals are `SevenZipError`s: damage or a failed frame checksum is `damaged(.zstandard)`, which a password is judged by, a cut stream is `truncated`, and a dictionary or an old format is `unsupported(.zstandard)`.

## Passwords
<!-- id: sevenzip-passwords; keys: 7zAES, SevenZipKeys, NumCyclesPower, key derivation, UTF-16LE, standardRoundBudget, wrongPasswordOrDamaged; src: TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/Secret.swift -->

- 7zAES's key is SHA-256 over the salt, the password in UTF-16LE, and a counter, run 2 to the NumCyclesPower times; the hash and AES-CBC are CommonCrypto's.
  7-Zip writes power 19.
- `SevenZipKeys.maxCyclesPower` is 24: a key that asks for more is `tooLarge(.keyDerivations)`.
  One archive's keys may cost at most `2^26` rounds in all (`standardRoundBudget`), so an archive that names a new salt for each folder is refused and does not hash for hours.
  Keys are kept by salt and cost, so each is derived once.
  The reader wipes its UTF-16LE password and cached keys when released, and the temporary buffers after each calculation.
- 7z holds no check of its password, so an encrypted header or file that does not read soundly is `wrongPasswordOrDamaged`, as in RAR 3 and 4.
  `provePassword` unpacks the quickest encrypted file to tell a wrong password before an import begins.
  It runs before any budget has seen the archive, so the bytes before the file and the file's own are held to the most any import may unpack (`OwnArchives.largestProof`), past which the archive's `memberTooLarge` refuses it.
  It asks the import's cancellation at every piece.
- The reader takes the password as typed and hashes it in UTF-16LE (`Secret.Scheme.utf16LittleEndian` names 7z among its users); the unlock flow is in [Password-protected books](protected-books.md).

## Limits
<!-- id: sevenzip-limits; keys: SevenZipLimits, ArchiveReaderLimits, 1 GB, 256 MB, dictionary, memory budget, header 64 MB; src: TextMouth/Archives/SevenZip/SevenZipHeader.swift, TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/RAR/RARArchive.swift -->

- The memory cap is the archive memory caps' (`ArchiveReaderLimits.standard`): 1 GB on the Mac and 256 MB on the iPhone, 100,000 members.
  One budget covers all the coders of a folder: each stage takes its dictionary or model from what the folder has left, and past it the folder is `tooLarge(.dictionary)`.
- A link (a Unix symlink, whose stream is its target path) has a stream of at most 64 KB (`SevenZipLimits.linkTarget`), since no budget counts it; a larger one is `tooLarge(.member)`.
- The decoders ask the import's cancellation while a member is skipped to, so a stream of bytes decoded on the way to a small file can be stopped.
- A header, packed or unpacked, is at most 64 MB, a folder has at most 8 coders, and a coder's properties are at most 256 bytes (`SevenZipLimits`).
- Every count is capped before anything is made for it, and no stream traps: each reader throws a `SevenZipError`.

## In the app
<!-- id: sevenzip-in-the-app; keys: OwnArchive, OwnArchives, stand-in, large-archive path, .cb7, Remove the password, SevenZipWording; src: TextMouth/Archives/OwnArchive.swift, TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Archives/ArchiveStandIn.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Services/Protection/ProtectionRemoval.swift, TextMouth/Parsers/PageImageArchive.swift, TextMouth/Parsers/RefusedFormatAdvice.swift -->

- `OwnArchive` is what an import needs of an archive TextMouth unpacks itself; RAR, 7z, and tar (see [Imports: tar archives and compressed files](imports-tar.md)) all conform.
  So the stand-in, a collection's one password question, and the large-archive path are written once against it (see [RAR archives](imports-rar.md#in-the-app-the-stand-in) and [Protected and large collections](protected-books.md#protected-and-large-collections)).
  `OwnArchives.kind(ofFileAt:)` tells the format by its first bytes, whatever the file is named.
- `OwnArchiveRefusal` is what each format's error comes to (damaged, password needed, wrong password, unsupported, too large), and each format has its own sentences: `SevenZipWording` for 7z.
  The sentences are:
  - "The 7z archive is damaged or incomplete.";
  - "The 7z archive is protected by a password.";
  - "The 7z archive is packed with NAME, which TextMouth can't read.";
  - "The 7z archive is packed in a way TextMouth can't read.";
  - "The 7z archive is too large for TextMouth to open."
  A wrong password or damage in an encrypted archive is the shared sentence "Wrong password, or the archive is damaged."
- .7z and .cb7 are document types on both platforms; `.cb7` is `BookFormat.comic`, and `PageImageArchive` reads a comic kept in a ZIP, RAR, 7z, or tar archive by its bytes.
  `RefusedFormatAdvice` no longer refuses either extension.
- A protected 7z archive is `ProtectionScheme.ownArchive`, since both are unlocked into the stand-in ZIP, and Remove the password rewrites a .cb7 as that ZIP under the same name, as it does a .cbr.
