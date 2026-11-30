# Zstandard samples

Frames for the tests of TextMouth's own Zstandard decoder (`TextMouth/Parsers/Zstandard`, phase 1 of Zstandard support).
TextMouth never runs zstd: each file is copied unchanged from zstd's own tests, or written by `Scripts/make-zstd-samples.py` with Python 3.14's standard library (`compression.zstd`, zstd 1.5.7).
`ZstdSampleTests` decodes every sample, in pieces of 1 byte to the whole file, and checks the size and SHA-256 that `streams.tsv` records, or the refusal it names; `ZstdFrameTests` cuts some of them at every block's boundary; `ZstdHostileBytesTests` changes their bytes, on GitHub only.
Each file's size and SHA-256 are in `../samples.tsv`.

- zstd: <https://github.com/facebook/zstd>, the folders `tests/golden-decompression`, `tests/golden-decompression-errors`, and `tests/golden-compression` of version 1.5.7. zstd is under the BSD 3-Clause License or GPLv2, and these files are used under the BSD licence (`Vendor/package-licenses/zstd/LICENSE`). Each golden-compression input is packed here at level 19 with a checksum, and only the packed form is kept.
- Made here: CC0-1.0. "Mixed text" is words, numbers, punctuation, line breaks, and a little markup from a seeded generator; "rows" is one 54-byte line again and again; "noise" is random bytes.

| File | Source | Licence | Holds |
|---|---|---|---|
| `text-l1.zst` | made here | CC0-1.0 | level 1, content size, no checksum: 150,000 bytes of mixed text, 2 blocks |
| `text-l3.zst` | made here | CC0-1.0 | level 3, content size and checksum: the same text |
| `text-l19.zst` | made here | CC0-1.0 | level 19, checksum, no content size: the same text |
| `text-l22.zst` | made here | CC0-1.0 | level 22, written as a stream: no content size, no checksum, a 128 MB window: the same text |
| `window-log-10.zst` | made here | CC0-1.0 | window_log 10 (a 1 KB window, so 1 KB blocks), checksum: 48,000 bytes of text, noise, and rows in 47 blocks |
| `window-log-20.zst` | made here | CC0-1.0 | window_log 20 (a 1 MB window), checksum: 156,000 bytes of text, noise, and rows |
| `window-log-27.zst` | made here | CC0-1.0 | window_log 27 (a 128 MB window), long-distance matching, checksum: the window-log-20 bytes twice |
| `noise.zst` | made here | CC0-1.0 | 16,000 random bytes: one raw block, checksum |
| `rows.zst` | made here | CC0-1.0 | rows to 400,000 bytes: 4 blocks, checksum |
| `rle-blocks.zst` | made here | CC0-1.0 | 2,000 bytes of text, 300,000 zero bytes as RLE blocks, then "end"; checksum |
| `empty.zst` | made here | CC0-1.0 | an empty frame: one empty raw block |
| `one-byte.zst` | made here | CC0-1.0 | one byte, "Q", with a checksum |
| `three-frames.zst` | made here | CC0-1.0 | three frames one after another: text, noise, and rows |
| `skippable.zst` | made here | CC0-1.0 | skippable frames before and between two frames, one of them empty |
| `dictionary.zst` | made here | CC0-1.0 | a frame packed with a trained dictionary (ID 1324030654), which is refused: TextMouth has no dictionary |
| `window-log-31.zst` | made here | CC0-1.0 | window_log 31: a 2 GB window, over both apps' limits, which is refused |
| `golden-block-128k.zst` | zstd `tests/golden-decompression/block-128k.zst` | BSD-3-Clause (zstd) | a compressed block of exactly 128 KB, which zstd before 1.5.2 refused: 131,068 zero bytes |
| `golden-empty-block.zst` | zstd `tests/golden-decompression/empty-block.zst` | BSD-3-Clause (zstd) | a compressed block of no literals and no sequences |
| `golden-rle-first-block.zst` | zstd `tests/golden-decompression/rle-first-block.zst` | BSD-3-Clause (zstd) | eight RLE blocks, the first of them first in the frame: 1 MB of zero bytes |
| `golden-zeroSeq_2B.zst` | zstd `tests/golden-decompression/zeroSeq_2B.zst` | BSD-3-Clause (zstd) | "0 sequences" in the two-byte form: "Hello World!" and a line break |
| `golden-error-off0.bin.zst` | zstd `tests/golden-decompression-errors/off0.bin.zst` | BSD-3-Clause (zstd) | a repeated offset that comes to 0: refused |
| `golden-error-truncated_huff_state.zst` | zstd `tests/golden-decompression-errors/truncated_huff_state.zst` | BSD-3-Clause (zstd) | FSE-coded Huffman weights too short for their second first state: refused |
| `golden-error-zeroSeq_extraneous.zst` | zstd `tests/golden-decompression-errors/zeroSeq_extraneous.zst` | BSD-3-Clause (zstd) | bytes after "0 sequences": refused |
| `golden-compression-http-l19.zst` | zstd `tests/golden-compression/http`, packed here | BSD-3-Clause (zstd) | its 1,189 bytes |
| `golden-compression-huffman-compressed-larger-l19.zst` | zstd `tests/golden-compression/huffman-compressed-larger`, packed here | BSD-3-Clause (zstd) | its 143 bytes |
| `golden-compression-large-literal-and-match-lengths-l19.zst` | zstd `tests/golden-compression/large-literal-and-match-lengths`, packed here | BSD-3-Clause (zstd) | its 199,998 bytes |
| `golden-compression-PR-3517-block-splitter-corruption-test-l19.zst` | zstd `tests/golden-compression/PR-3517-block-splitter-corruption-test`, packed here | BSD-3-Clause (zstd) | its 262,144 bytes |
| `streams.tsv` | made here | CC0-1.0 | each sample's expected result: "decodes" with its size and SHA-256, or the refusal |
