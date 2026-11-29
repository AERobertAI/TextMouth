# Tests of the RAR reader
<!-- id: rar-reader-tests; keys: FMT58, RAR, .cbr, RAR5Builder, hostile bytes, corpus, samples.tsv, skipUnlessGitHubRunner; src: Scripts/test/areas.conf, TextMouthProductionTests/RARCorpusTests.swift, TextMouthProductionTests/RARLegacyCorpusTests.swift, TextMouthProductionTests/RARHostileBytesTests.swift, TextMouthProductionTests/RARImportTests.swift, TextMouthProductionTests/RARTestSupport.swift, TestData/format-samples/rar/README.md, TestData/format-samples/rar-legacy/README.md -->

Part of [TextMouth's documentation](../../README.md).
The reader is described in [Imports: RAR archives](../architecture/state/imports-rar.md).

- The classes are in the `rar` area of `Scripts/test/areas.conf`.
  Run it with `python3 Scripts/test/run-area.py rar`, and ask for it by `--areas rar` in a train.
- The shared parts have a class each: `RARBitReaderTests`, `RARHuffmanTests`, `RARWindowTests`, `RARUnpackerTests`, and `RARFiltersTests`.
  The legacy decoders have `RARLegacyDecoderTests`, `RARPPMdModelTests`, `RARVMTests`, and `RAR3FilterTests`.
- The container and its crypto are `RARArchiveTests` and `RARCryptoTests`, and the app's half is `RARImportTests`: the stand-in, a .cbr comic, a protected archive through the unlock flow, and a RAR archive of books.
  `RARTestSupport` builds RAR 5 archives (`RAR5Builder`), since TextMouth never runs a RAR program.
- The corpus tests unpack every member of every sample and compare its size and CRC32 with the archive's own record: `RARCorpusTests` for RAR 5 and the container (`TestData/format-samples/rar/`), `RARLegacyCorpusTests` for RAR 1.5 to 4 (`TestData/format-samples/rar-legacy/`).
- Each folder's README.md says where every archive came from, its licence, and what it holds; `samples.tsv` has each file's size and SHA-256.
  None was made here: they are copied unchanged from the test files of rars, libarchive, SharpCompress, and ssokolow/rar-test-files, under their licences.
  Add a sample to both the README and `samples.tsv`.
- `RARHostileBytesTests` feeds random and changed bytes through every byte-level reader.
  Every test in it runs on GitHub's runners only (`TestMachine.skipUnlessGitHubRunner`), because an input that finds a trap would end the test host, which on the Mac puts a crash report on the user's screen (see [Tests on GitHub Actions](testing-github.md)).
  Its inputs come from a seeded generator, so each run is the same.
