# Imports: Zstandard
<!-- id: imports-zstd; keys: FMT62, Zstandard, zstd, .zst, .tzst, RFC 8878, ZstdDecoder, educational decoder; src: TextMouth/Parsers/Zstandard/ZstdDecoder.swift, TextMouth/Models/RefusedFormatAdvice.swift, Issues/FMT62.md -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
TextMouth has a Zstandard decoder of its own, in Swift, on the Mac and on the iPhone (FMT62, phase 1).
It follows RFC 8878 and the educational decoder of zstd, whose BSD licence ships in both apps (see [Third-party code](../../developer/third-party-code.md)).
No import path calls it yet, so `.zst` and `.tzst` are still refused.
The refusal is `RefusedFormatAdvice.zstandard`, "TextMouth can't read Zstandard files yet.", and `StreamCompression.zstandard` has its slot in [tar's stream seam](imports-tar.md#one-seam-for-the-compressions), which throws `unsupported(.zstandard)`.
Phase 2 (in `Issues/FMT62.md`) wires it into tar and 7z.
Its tests are in [Tests of the tar and Zstandard readers](../../developer/testing-tar.md).

## The decoder and its API
<!-- id: zstd-decoder-api; keys: ZstdDecoder, feed, next, finish, read(from:), decode, ZstdFrameHeader, skippable frame; src: TextMouth/Parsers/Zstandard/ZstdDecoder.swift, TextMouth/Parsers/Zstandard/ZstdFrame.swift, TextMouth/Parsers/Zstandard/ZstdBlock.swift, TextMouth/Parsers/Zstandard/ZstdFSE.swift, TextMouth/Parsers/Zstandard/ZstdHuffman.swift, TextMouth/Parsers/Zstandard/ZstdBits.swift, TextMouth/Parsers/Zstandard/ZstdXXHash64.swift -->

- `ZstdDecoder(windowLimit:)` reads a stream of one or more frames; skippable frames are passed over, however long, without being held.
- Input goes in by `feed(_:)` in pieces of any size, and decoded bytes come out of `next()` a block at a time, 128 KB at most, or nil when it needs more input.
  `read(from:)` does both for a caller that pulls its input and returns an empty array once the stream has ended soundly.
  `finish()` says the input ended: `truncated` when it ended inside a frame or held no frame.
  `decode(_:windowLimit:outputLimit:)` decodes a whole stream held in memory.
- A block is decoded as soon as the whole block is there, and a frame's content checksum (the low 32 bits of XXH64) is checked at its end.
  The caller must not commit a member until `read(from:)` has returned its empty array, since the last block of a frame is returned before its checksum is checked: a bad checksum is then `checksumMismatch`.
- After an error the decoder is in no state to go on: the caller stops and shows nothing of the frame that failed.
- The files: `ZstdFrame` (frame headers), `ZstdBlock` (literals and sequences), `ZstdFSE` and `ZstdHuffman` (the tables), `ZstdBits` (the backward bitstream), `ZstdWindow` (the decoded bytes matches copy from), and `ZstdXXHash64`.
- Every stream is treated as hostile: each reader throws a `ZstdError` and never traps.

## Memory
<!-- id: zstd-memory-bound; keys: windowLimit, ZstdWindow, outputLimit, tooLarge, window, memoryInUse; src: TextMouth/Parsers/Zstandard/ZstdDecoder.swift, TextMouth/Parsers/Zstandard/ZstdWindow.swift, TextMouth/Parsers/Zstandard/ZstdError.swift -->

- Memory is the frame's window plus one block (the buffer, which wraps when the next block would not fit), the block's literals, the tables, and the input not yet decoded, which stays under one block and one piece when the caller feeds only when `next()` returns nil.
- The buffer grows as it is written, so a frame that declares a large window and decodes to little costs little, and a frame whose declared content is smaller than the window needs only the content.
- A frame whose window, or single-segment content, is over `windowLimit` is `tooLarge(.window)`, refused before anything is allocated.
  The callers are to pass the archive memory caps (1 GB on the Mac, 256 MB on the iPhone).
  `windowLimit` is kept a block below `Int.max`, so a caller that passes `Int.max` for no limit cannot overflow the buffer's size.
- Streaming has no cap on decoded size: only `decode` has `outputLimit` (`tooLarge(.output)`), so a streaming caller's own limits must bound the output.

## What it does not read
<!-- id: zstd-not-read; keys: dictionary, needsDictionary, oldFormat, legacy, pre-1.0, ZstdError, notZstandard; src: TextMouth/Parsers/Zstandard/ZstdError.swift, TextMouth/Parsers/Zstandard/ZstdDecoder.swift; status: incomplete; issues: FMT62 -->

- A frame that names a dictionary is `needsDictionary`: TextMouth has none.
- The formats before 0.8 (2016), told by their magic numbers, are `oldFormat`; only RFC 8878's format is read.
- A window over the caller's limit is `tooLarge(.window)`.
- Bytes that begin neither a frame nor a skippable frame are `notZstandard`; the same bytes after a frame are `damaged(.trailingData)`.
- Where zstd 1.5.7's own decoder is stricter than the educational one (four Huffman streams need six literals or more, bytes after "0 sequences", reserved bits), this follows zstd 1.5.7.
