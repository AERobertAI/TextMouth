# Imports: Zstandard
<!-- id: imports-zstd; keys: FMT62, Zstandard, zstd, .zst, .tzst, RFC 8878, ZstdDecoder, educational decoder; src: TextMouth/Parsers/Archives/Zstandard/ZstdDecoder.swift, TextMouth/Parsers/RefusedFormatAdvice.swift, Issues/FMT62.md -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
TextMouth has a Zstandard decoder of its own, in Swift, on the Mac and on the iPhone (FMT62).
It follows RFC 8878 and the educational decoder of zstd, whose BSD licence ships in both apps (see [Third-party code](../../developer/third-party-code.md)).
Two callers use it: [tar's stream seam](imports-tar.md#one-seam-for-the-compressions) (`ZstandardStream`), which reads `.tar.zst`, `.tzst`, and a single `.zst`, and [the 7z reader's](imports-7z.md#the-container-and-its-coders) Zstandard coder (`SevenZipZstdStream`).
Its tests are in [Tests of the tar and Zstandard readers](../../developer/testing-tar.md).

## The decoder and its API
<!-- id: zstd-decoder-api; keys: ZstdDecoder, feed, next, finish, read(from:), decode, ZstdFrameHeader, skippable frame; src: TextMouth/Parsers/Archives/Zstandard/ZstdDecoder.swift, TextMouth/Parsers/Archives/Zstandard/ZstdFrame.swift, TextMouth/Parsers/Archives/Zstandard/ZstdBlock.swift, TextMouth/Parsers/Archives/Zstandard/ZstdFSE.swift, TextMouth/Parsers/Archives/Zstandard/ZstdHuffman.swift, TextMouth/Parsers/Archives/Zstandard/ZstdBits.swift, TextMouth/Parsers/Archives/Zstandard/ZstdXXHash64.swift -->

- `ZstdDecoder(windowLimit:decodedSize:)` reads a stream of one or more frames; skippable frames are passed over, however long, without being held.
  `decodedSize` is for a caller that knows what the stream decodes to (the 7z coder), and is nil for a file read alone.
- `ZstdDecoder.startsStream(_:)` says whether a file's first four bytes, read little-endian, begin a stream: a frame, a skippable frame, or an old format's magic number, which the decoder then refuses in words of its own.
  `StreamCompression(start:)` uses it, so a file that begins with a skippable frame is found by its bytes.
- Input goes in by `feed(_:)` in pieces of any size, and decoded bytes come out of `next()` a block at a time, 128 KB at most, or nil when it needs more input.
  `read(from:)` does both for a caller that pulls its input and returns an empty array once the stream has ended soundly.
  `finish()` says the input ended: `truncated` when it ended inside a frame or held no frame.
  `decode(_:windowLimit:outputLimit:)` decodes a whole stream held in memory.
- A block is decoded as soon as the whole block is there, and a frame's content checksum (the low 32 bits of XXH64) is checked at its end.
  The caller must not commit a member until `read(from:)` has returned its empty array, since the last block of a frame is returned before its checksum is checked: a bad checksum is then `checksumMismatch`.
  Both callers decode to the end first: tar lists a compressed archive by decoding all of it, so a bad last checksum adds nothing to the library, and the 7z coder reads the rest of the last frame before it gives the last bytes.
- After an error the decoder is in no state to go on: the caller stops and shows nothing of the frame that failed.
- The files: `ZstdFrame` (frame headers), `ZstdBlock` (literals and sequences), `ZstdFSE` and `ZstdHuffman` (the tables), `ZstdBits` (the backward bitstream), `ZstdWindow` (the decoded bytes matches copy from), and `ZstdXXHash64`.
- Every stream is treated as hostile: each reader throws a `ZstdError` and never traps.

## Memory
<!-- id: zstd-memory-bound; keys: windowLimit, ZstdWindow, outputLimit, tooLarge, window, memoryInUse; src: TextMouth/Parsers/Archives/Zstandard/ZstdDecoder.swift, TextMouth/Parsers/Archives/Zstandard/ZstdWindow.swift, TextMouth/Parsers/Archives/Zstandard/ZstdError.swift -->

- Memory is the frame's window plus one block (the buffer, which wraps when the next block would not fit), the block's literals, the tables, and the input not yet decoded, which stays under one block and one piece when the caller feeds only when `next()` returns nil.
- The buffer grows as it is written, so a frame that declares a large window and decodes to little costs little, and a frame whose declared content is smaller than the window needs only the content.
  It grows by `ArchiveWindowGrowth.hold`, which RAR's window uses too: doubling to 32 MB, then the whole capacity at once, so a growth never holds more than the capacity plus 32 MB.
- A frame whose window, or single-segment content, is over `windowLimit` is `tooLarge(.window)`, refused before anything is allocated.
  The callers pass the archive memory caps (1 GB on the Mac, 256 MB on the iPhone), as `ArchiveReaderLimits.standard` holds them.
  `windowLimit` is kept a block below `Int.max`, so a caller that passes `Int.max` for no limit cannot overflow the buffer's size.
- Streaming has no cap on decoded size of its own: only `decode` has `outputLimit` (`tooLarge(.output)`), so a streaming caller's limits bound the output.
  Tar's is the stream limit (`TarArchive.largestStream`, 9 GB), and the 7z coder's is its declared size.
- With `decodedSize` set, no frame needs a window larger than that size, a stream that decodes past it is `damaged`, and the stream ends with the frame that decodes its last byte (`hasReachedKnownEnd`).
  What follows that frame is never read: an encrypted folder's AES stage hands on the zeros that pad its last block, and a further frame is ignored, as LZMA ignores what follows its size.

## What it does not read
<!-- id: zstd-not-read; keys: dictionary, needsDictionary, oldFormat, legacy, pre-1.0, ZstdError, notZstandard; src: TextMouth/Parsers/Archives/Zstandard/ZstdError.swift, TextMouth/Parsers/Archives/Zstandard/ZstdDecoder.swift -->

- A frame that names a dictionary is `needsDictionary`: TextMouth has none.
- The formats before 0.8 (2016), told by their magic numbers, are `oldFormat`; only RFC 8878's format is read.
- A window over the caller's limit is `tooLarge(.window)`.
- Bytes that begin neither a frame nor a skippable frame are `notZstandard`; the same bytes after a frame, zeros too, are `damaged(.trailingData)`, as the zstd tool refuses them.
  A skippable frame after the last frame is fine.
- Where zstd 1.5.7's own decoder is stricter than the educational one (four Huffman streams need six literals or more, bytes after "0 sequences", reserved bits), this follows zstd 1.5.7.

## What a listener hears
<!-- id: zstd-wording; keys: ZstdWording, zstd.needsDictionary, zstd.oldFormat, TarError, SevenZipError, compressedDamaged; src: TextMouth/Parsers/Archives/OwnArchive.swift, TextMouth/Parsers/Archives/Tar/TarError.swift, TextMouth/Parsers/Archives/SevenZip/SevenZipError.swift -->

- `ZstdError` has sentences in `OwnArchive.swift`: damage, a cut, a bad checksum, and a tail say `TarWording.compressedDamaged`, and a window past the cap says `TarWording.tooLarge`.
  Two are Zstandard's own: `zstd.needsDictionary` and `zstd.oldFormat` (`ZstdWording`).
- Tar maps a refusal in `TarError.init(zstandard:)`: damage and a bad checksum to `damaged(.zstandard)` and `damaged(.zstandardChecksum)`, a cut to `damaged(.truncatedStream)`, a window to `tooLarge(.dictionary)`, and the other two to `unsupported(.zstandard)`.
- 7z maps one in `SevenZipError.init(zstandard:)`: damage and a bad frame checksum to `damaged(.zstandard)`, which a password is judged by, a cut to `truncated`, and a window to `tooLarge(.dictionary)`.
  A frame's checksum is a coder's, so a failed one ends the folder's stream, unlike the archive's own CRC32 (`checksumMismatch`).
- `RefusedFormatAdvice` no longer refuses `.zst` or `.tzst`, and 7z's unsupported-method sentence no longer names Zstandard.
- The shared little-endian reader, `littleEndian(at:count:)` in the shared section of `RARVolume.swift`, serves the frame, block, and table readers here, `RARBytes`, and `SevenZipCursor`.
  Zstandard has no reader of its own.

## In the apps
<!-- id: zstd-in-the-apps; keys: Info.plist, com.textmouth.zstd-archive, com.textmouth.tar-zstd-archive, document type, application/zstd, .zstd; src: TextMouth/Resources/Info.plist, TextMouth/Platform/iOS/Info.plist, TextMouth/Services/FileImportService.swift, TextMouth/Parsers/Archives/ArchiveBudget.swift -->

- Both apps declare the document type "Zstandard Compressed File" for `.zst` and `.tzst` (a `.tar.zst` ends in `.zst`).
  The types are `com.textmouth.zstd-archive` (MIME `application/zstd`) and `com.textmouth.tar-zstd-archive`, imported in both `Info.plist` files and in `FileImportService`'s list, because macOS declares neither.
  `.zstd` is not claimed.
- `TarArchive.compressionExtensions` holds `zst`, and `ArchiveBudget.archiveExtensions` holds `tzst`, as `tgz` and `txz` are held.
