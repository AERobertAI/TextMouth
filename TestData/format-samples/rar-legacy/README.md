# RAR 1.5 to 4 samples

Archives for the RAR 1.5, 2.0, and 2.9 decoders, PPMd, the RAR 3 virtual machine, and its filters (FMT58).
`RARLegacyCorpusTests` unpacks every member and checks its size and CRC32 against the archive's own record.
None was made by running RAR here: each is copied unchanged from another project's tests, under that project's licence.
No archive has a password.
`../samples.tsv` holds each file's size and SHA-256.

- rars: <https://github.com/bitplane/rars>, `crates/rars/tests/fixtures/rar15_40/`, Apache-2.0; its `LICENSES.md` lists each fixture.
- libarchive: <https://github.com/libarchive/libarchive>, `libarchive/test/*.rar.uu`, uudecoded, BSD-2-Clause.
- SharpCompress: <https://github.com/adamhathcock/sharpcompress>, `tests/TestArchives/Archives/`, MIT.
- `ppmd-lz-repeat-rar3.cbr` is ssokolow/rar-test-files' `testfile.rar3.cbr` (CC0-1.0), by way of rars.

## The files

- `filter-delta-64-channels.rar` (from `crates/rars/tests/fixtures/rar15_40/rarvm/delta_64_channels.rar`; Apache-2.0): RAR 2.9 standard delta filter with 64 channels in a register.
  Holds `delta64.bin` (25,600 bytes).
- `filter-solid-e8-offset.rar` (from `crates/rars/tests/fixtures/rar15_40/rarvm/solid_e8_filter_member_offset.rar`; Apache-2.0): solid: an E8 filter in the second member, whose position counts from that member's start.
  Holds `lead.txt` (800 bytes), `tiny_e8e9.exe` (5,884 bytes).
- `final-match-overrun-rar15.rar` (from `crates/rars/tests/fixtures/rar15_40/final_match_overrun/rar15.rar`; Apache-2.0): RAR 1.5, solid: the first member's declared size ends inside its last match.
  Holds `first.bin` (1,990 bytes), `second.bin` (1,050 bytes).
- `final-match-overrun-rar20.rar` (from `crates/rars/tests/fixtures/rar15_40/final_match_overrun/rar20.rar`; Apache-2.0): RAR 2.0, solid: the first member's declared size ends inside its last match, and the second reads the overrun from the window.
  Holds `first.bin` (1,990 bytes), `second.bin` (1,050 bytes).
- `final-match-overrun-rar29.rar` (from `crates/rars/tests/fixtures/rar15_40/final_match_overrun/rar29.rar`; Apache-2.0): RAR 2.9, solid: the first member's declared size ends inside its last match, and the second reads the overrun from the window.
  Holds `first.bin` (1,990 bytes), `second.bin` (1,050 bytes).
- `libarchive-compress-best.rar` (from `libarchive/test/test_read_format_rar_compress_best.rar.uu`; BSD-2-Clause): WinRAR's own PPMd (method best): an HTML page twice, a link, and a short text.
  Holds `LibarchiveAddingTest.html` (20,111 bytes), `testlink` (25 bytes), `testdir/test.txt` (20 bytes), `testdir/LibarchiveAddingTest.html` (20,111 bytes).
- `libarchive-damaged-invalid1.rar` (from `libarchive/test/test_read_format_rar_invalid1.rar.uu`; BSD-2-Clause): damaged on purpose (a libarchive fuzzing find): 12 packed bytes that end inside a block header.
  Holds `test` (3 bytes).
- `libarchive-damaged-unbound-staticdata.rar` (from `libarchive/test/test_read_format_rar_unbound_staticdata.rar.uu`; BSD-2-Clause): hostile (a libarchive fuzzing find): a filter record whose program overstates its static data; read without a trap.
  Holds `poc_b76.txt` (4 bytes).
- `libarchive-filter-incomplete-block.rar` (from `libarchive/test/test_read_format_rar_filter_incomplete_block.rar.uu`; BSD-2-Clause): RAR 3: a delta filter whose stretch crosses a block's end.
  Holds `f2500.bin` (10,000 bytes).
- `libarchive-filter.rar` (from `libarchive/test/test_read_format_rar_filter.rar.uu`; BSD-2-Clause): WinRAR's own E8E9 and delta filters over a 204 KB program.
  Holds `bsdcat.exe` (204,288 bytes).
- `libarchive-lowdist-reset.rar` (from `libarchive/test/test_read_format_rar3_lowdist_reset.rar.uu`; BSD-2-Clause): RAR 3: the repeated low distance bits start again with each block.
  Holds `lowdist-reset.bin` (64 bytes).
- `libarchive-multi-lzss-blocks.rar` (from `libarchive/test/test_read_format_rar_multi_lzss_blocks.rar.uu`; BSD-2-Clause): RAR 3 LZ: 20 MB from 20 KB, many blocks, the 4 MB window wrapped four times.
  Holds `multi_lzss_blocks_test.txt` (20,131,111 bytes).
- `ppmd-damaged-cut-mid-symbol.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/salvage_cut_mid_symbol.rar`; Apache-2.0): damaged on purpose: a solid PPMd archive whose first member runs out of input inside a symbol; every member is refused.
  Holds `m0.txt` (1,503 bytes), `m1.txt` (1,505 bytes).
- `ppmd-damaged-escape-past-root.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/salvage_escape_past_root.rar`; Apache-2.0): damaged on purpose: a solid PPMd archive whose first member escapes past the root context; every member is refused.
  Holds `m0.txt` (1,503 bytes), `m2.txt` (1,500 bytes).
- `ppmd-embedded-filter.rar` (from `crates/rars/tests/fixtures/rar15_40/rarvm/ppmd_embedded_vm_filter.rar`; Apache-2.0): filter records (E8 and delta) carried inside a PPMd stream.
  Holds `ppmd_branch_mix.bin` (710,400 bytes).
- `ppmd-lorem-rar300.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/ppmd_lorem_rar300.rar`; Apache-2.0): RAR 3.00 PPMd: 127 KB of text in one member.
  Holds `lorem_127k.txt` (130,048 bytes).
- `ppmd-lz-match-rar300.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/ppmd_lz_match_rar300.rar`; Apache-2.0): RAR 3.00 PPMd: a stream with embedded LZ distance matches.
  Holds `repeated_phrase_64k.txt` (44,544 bytes).
- `ppmd-lz-repeat-rar3.cbr` (from `crates/rars/tests/fixtures/rar15_40/ppmd/ppmd_lz_repeat_rar3.cbr`; CC0-1.0): RAR 3 PPMd: two tiny members whose streams hold one-byte LZ repeats.
  Holds `testfile.jpg` (220 bytes), `testfile.png` (87 bytes).
- `ppmd-solid-rar300.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/ppmd_solid_rar300.rar`; Apache-2.0): RAR 3.00 PPMd, solid: the model carries from the first member to the second.
  Holds `solid_lorem_a.txt` (98,304 bytes), `solid_lorem_b.txt` (98,304 bytes).
- `ppmd-solid-restarts-rar393.rar` (from `crates/rars/tests/fixtures/rar15_40/ppmd/ppmd_solid_restarts_rar393.rar`; Apache-2.0): RAR 3.93 PPMd, solid, 1 MB order-61 model: the memory runs out and the model restarts seven times across eight members.
  Holds `part0.txt` (49,152 bytes), `part1.txt` (49,152 bytes), `part2.txt` (49,152 bytes), `part3.txt` (49,152 bytes), `part4.txt` (49,152 bytes), `part5.txt` (49,152 bytes), `part6.txt` (49,152 bytes), `part7.txt` (49,152 bytes).
- `rar15-solid.rar` (from `crates/rars/tests/fixtures/rar15_40/solid_flag_cleared_rar15.rar`; Apache-2.0): RAR 1.5, solid by the archive's flag alone: the second member is 46 packed bytes for 2,700.
  Holds `a.txt` (2,700 bytes), `b.txt` (2,700 bytes).
- `rar154-readme.rar` (from `crates/rars/tests/fixtures/rar15_40/rar154/readme_154_normal.rar`; Apache-2.0): RAR 1.54: one text member.
  Holds `README.md` (4,198 bytes).
- `rar20-keep-tables.rar` (from `crates/rars/tests/fixtures/rar15_40/rar250/unpack20_keep_tables.rar`; Apache-2.0): RAR 2.0: blocks that give their code lengths as changes to the block before.
  Holds `SHIFT.BIN` (88,000 bytes), `NOTES.TXT` (395 bytes).
- `rar20-multiblock.rar` (from `crates/rars/tests/fixtures/rar15_40/rar250/unpack20_multiblock.rar`; Apache-2.0): RAR 2.0: several blocks in one member.
  Holds `multiblock.bin` (16,384 bytes).
- `rar250-audio.rar` (from `crates/rars/tests/fixtures/rar15_40/rar250/AUDIO.RAR`; Apache-2.0): RAR 2.50 sound mode: a stereo WAV.
  Holds `PCM_LR.WAV` (32,768 bytes).
- `rar250-biglz.rar` (from `crates/rars/tests/fixtures/rar15_40/rar250/BIGLZ.RAR`; Apache-2.0): RAR 2.50 LZ: 164 KB with long matches.
  Holds `BIGLZ.BIN` (167,936 bytes).
- `rar250-solid.rar` (from `crates/rars/tests/fixtures/rar15_40/rar250/SOLID.RAR`; Apache-2.0): RAR 2.50 LZ, solid: two members.
  Holds `SOLID1.TXT` (15,840 bytes), `SOLID2.TXT` (13,800 bytes).
- `sharpcompress-rar15.rar` (from `tests/TestArchives/Archives/Rar15.rar`; MIT): RAR 1.5 from an old RAR: a program, a picture, and a text.
  Holds `EXE/TEST.EXE` (45,056 bytes), `JPG/TEST.JPG` (40,372 bytes), `TECT.TXT` (15,498 bytes).
- `sharpcompress-rar2.rar` (from `tests/TestArchives/Archives/Rar2.rar`; MIT): RAR 2 (method best): the same program, picture, and text.
  Holds `exe/test.exe` (45,056 bytes), `jpg/test.jpg` (40,372 bytes), `????.txt` (15,498 bytes).
- `solid-rar300.rar` (from `crates/rars/tests/fixtures/rar15_40/rar300/solid_rar300.rar`; Apache-2.0): RAR 3.00 LZ, solid: three members sharing one window and one block's tables.
  Holds `hello.txt` (30 bytes), `tiny.txt` (9 bytes), `bigtext_64k.bin` (65,536 bytes).
- `vm-generic-delta.rar` (from `crates/rars/tests/fixtures/rar15_40/rarvm/generic_delta_padding_mutation.rar`; Apache-2.0): a changed delta program, so the virtual machine runs it over 1 MB in four stretches.
  Holds `itanium_synthetic_bundles.bin` (1,048,576 bytes).
- `vm-static-data-call-ret.rar` (from `crates/rars/tests/fixtures/rar15_40/rarvm/generic_static_data_call_ret.rar`; Apache-2.0): a filter program that is not one of the six: static data, CALL and RET; runs in the virtual machine.
  Holds `static_call.bin` (4,096 bytes).
- `zero-fill-rar20.rar` (from `crates/rars/tests/fixtures/rar15_40/zero_fill/rar20.rar`; Apache-2.0): RAR 2.0: matches that reach before the first byte and read zeros.
  Holds `zerofill.bin` (240 bytes).
- `zero-fill-rar29.rar` (from `crates/rars/tests/fixtures/rar15_40/zero_fill/rar29.rar`; Apache-2.0): RAR 2.9: matches that reach before the first byte and read zeros.
  Holds `zerofill.bin` (240 bytes).
