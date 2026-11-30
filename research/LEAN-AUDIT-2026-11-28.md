# Lean audit, November 28, 2026

A review of nearly the whole app (main at 66df26de0), aimed at a leaner and cleaner codebase.
17 Sonnet audits covered slices of the app (A01-A15 by folder, X1 and X2 across the whole app).
Opus verifiers checked every finding against the code; an Opus consolidator merged the overlaps and wrote this report.
Nothing was built, run, or changed.

## Summary

- Findings: 190 in all. 163 were real (some narrowed or corrected by the verifiers), and 27 were mistaken or not worth doing (see [Rejected findings](#rejected-findings)).
- After merging, the 163 make **103 issue drafts**: 98 refactors and 5 bugs. One real finding (#161) is not filed, because its verdict is to leave the code alone unless it is measured to be slow.
- Lines: about **3,400 lines** deleted from the app's sources if every draft lands, with overlaps counted once. On top of that, about **790 lines** of TranscriptAccuracy move from the app into the test target, and about **250 more** go if the user approves retiring ListeningDayKeyMigration (L67). These are the auditors' estimates, which the verifiers lowered where they ran high. Expect the real total to come in lower.
- Binary: small. DEAD_CODE_STRIPPING already drops unreferenced functions, so the saving comes from type metadata, conformances, accessors, and reflection names that stay. A rough guess is tens of KB per app, perhaps up to about 150 KB on the Mac, mostly from L02 (Book's 52 hand-written accessors), L71 (TranscriptAccuracy), and L14 (the wording getters). None of this has been measured. Run the size gate on GitHub before and after.
- Real bugs: 5 (L10, L68, L70, L88, L100). Several refactors also fix a small behaviour slip in passing, listed under [Bugs found](#bugs-found).
- Speed: most changes are about clarity. A few remove real per-call waste: L01 (hashing ~52 fields per Book hash), L25 (two arrays allocated per MOBI tag), L60 (the whole feed record copied and compared on each item change), and the regexes compiled on every call (L38).

### The top ten by value

| # | Draft | Why |
|---|---|---|
| 1 | L71 TranscriptAccuracy's measurement code to the test target | About 790 lines of test-only code shipped in both apps |
| 2 | L01 Book.hash(into:) by id alone | P1. Today every hash combines ~52 fields. A 1-line body, low risk |
| 3 | L03 Delete dead code (sweep) | P1. About 70 lines with no callers at all |
| 4 | L75 LibraryViewModel dead and test-only methods | P1. About 70 lines |
| 5 | L94 ReaderViewModel's 22 targeted-command sinks | P1. About 85 lines of one repeated guard |
| 6 | L14 One CommonWording for Cancel, OK, Save, and the rest | About 200-250 lines of getters repeated across ~30 files |
| 7 | L96 secondaryCaption, SettingHint, sectionHeading modifiers | About 175 lines of repeated modifier chains in the Mac views |
| 8 | L93 One window-command routing entry and onWindowCommand modifier | About 110 lines, and one rule instead of four copies |
| 9 | L05 + L06 MenuCommands: PostingCommand and @Entry focused values | About 155 lines together |
| 10 | L02 Book's stored fields in one Fields struct | About 550 lines, the biggest single cut, but high risk. Do it last, on its own branch |

### Numbering

Neither R nor O is used as an ID family in Issues/ or the old TODOs ("RF64" appears only as a format name).
The families in use are B, FR, FMT, FU, Q, TL, DOC, QN, DR, PG, V, and the imported A, P, T, S, I, C, ST, PERF, and REV.
The tracker had no refactor kind; it was added (`refactor`, family R) before these were filed.
R is the better letter: O reads like a zero in R01-style IDs, and REV (review follow-ups) is a separate family, so R01 cannot collide with REV07.

### Order of work

1. The five bugs.
2. The P1 drafts (L01, L03, L25, L75, L83, L94).
3. The shared helpers that other drafts build on: L20 (hex), L21 (whitespace), L16 (byte reading), L26 (Ascii), L27 (XML predicates), L64 (log helpers), L37 (isFolder).
4. Everything else, one area per branch.
5. L02 (Book fields) last, alone, guarded by BookBoxTests, UnknownKeysTests, and the TestData round-trip tests.

Drafts that add an interface line must translate it into all 24 languages before merging (L10, L88; L07 reuses existing keys).
Drafts that add a source file need xcodegen (L16, L19, L37, L64, L74, L96, and the test-support files of L04, L33 and L71).

## Models

**L01. Book.hash(into:) hashes ~52 fields; the id alone is valid** (#1). P1, low risk, ~53 lines.
`TextMouth/Models/Book.swift` 1114-1170. Replace the body with `hasher.combine(storage.id)`, with a comment that == compares the id among its fields, so equal books hash equal. Keep ==. BookBoxTests:51 and UnknownKeysTests:1017 only assert that equal books hash equal, which still holds.

**L02. Book: move the stored fields into one Fields struct** (#0). P2, high risk, ~550 lines, KB.
`Book.swift` 411-530 (Storage, copy()), 532-1000 (makeUnique and the accessors), 1002-1436 (encode, ==, hash, init, init(from:)). Each of these lists every field by hand.
Change: `struct Fields: Hashable` holds the fields. Storage becomes `final class Box { var fields: Fields }`, so makeUnique is `storage = Box(storage.fields)` and copy() goes. Replace the per-field accessors with `@dynamicMemberLookup` and a `WritableKeyPath<Fields, T>` subscript with get, set (makeUnique first), and _modify. Keep `id` read-only. == keeps its `===` fast path, then compares fields. encode and the lenient init(from:) stay hand-written (CodingKeys, LenientFields) but read `fields.x`. Leave makeBookInfo and init(record:). The doc comments move onto the Fields properties. Do it on its own branch after L01.

**L03. Delete dead code** (#5, #18 part, #85, #104, #119, #140). P1, low risk, ~70 lines.
No caller anywhere in the app or tests:
- `Book.effectiveSkipForwardUnit` and `effectiveSkipBackwardUnit` (Book.swift 1452-1462).
- `Library.bookByHash` (Library.swift 1120-1122).
- `KeyboardShortcutManager.stopMonitoring` (582-587), `FileImportService.deleteBookFile(at:)` (2695-2705), `FileImportService.importDAISYAudioZip(from:toFolder:)` (2846-2851).
- `SyncEngine.currentCursors()` (SyncEngine.swift 494-495).
- `ReaderViewModel.formattedPercentComplete` (1127-1129) and `percentAtHeading` (1159-1164).
- `struct ShortcutRow` (SettingsView.swift 616-630).

Test-only, deleted with their assertions: `KeyboardShortcutManager.primaryDisplayString(for:)` (434-437, assertion ImportAndShortcutPolicyTests:258), then `ShortcutAction.noneName` (KeyboardShortcut.swift 2366-2371, assertion ShortcutsSettingsTabTests:717). Keep the "common.none" key unless a grep shows nothing else uses it.

**L04. Move the Models' test-only members into the test target** (#6, #17, #18). P3, low risk, ~85 lines.
- `DocumentContent.allText` (140-142) and `AudioOriginalPolicy.saveGlobal` (137-145) move to extensions in TextMouthProductionTests.
- `AudioEdit.changesAudio` (90-99): delete it with its one assertion (AudioEditorEditingTests:82), or move it.
- `usesRichMetadataEditor` (Book.swift 282) drives a loop in LibraryCloudBookInfoTests:326, so move it.
- PlaceRelocator's four convenience inits (297-322) move to a new `PlaceRelocator+Testing.swift`.
- Delete `RemovalMode.outcomePhrase(plural:)` (RemovalWording.swift 149-165) and its test (FeedUIDeleteFeedTests 136-138).
- Replace `Library.unopenedBooks()` (1112-1114) in tests with `booksForCategory(.unopened, ...)`, then delete it.
- Move `KeyBinding.namedKeys` (KeyboardShortcut.swift 1404), `ShortcutScope.overlaps` (706-710), and `PatienceDiff.partners` (56-58) to test support, or have the tests use what they wrap.
- Keep `QuitReason.forgetPowerOff` (it writes private state) and the sandbox pair in TextMouthRuntime (hosted tests run inside the app).

**L05. MenuCommands: one PostingCommand for the Button-posts-a-notification blocks** (#2). P2, low risk, ~90 lines.
`TextMouth/App/MenuCommands.swift` 195-620, 700-725, 900-910. Add `struct PostingCommand: View` (action, notification name, shortcuts, front kind) whose body is the Button plus `.menuCommandKey`. Keep the name a separate argument: it does not always match the action (.openBook posts .openBookFile). Leave the non-posting bodies (newRecording). Share the repeated observed-object properties and `init(shortcuts:)` only where the Commands structs really are identical.

**L06. MenuCommands: 13 FocusedValueKey structs to @Entry** (#3). P2, low risk, ~65 lines.
MenuCommands.swift 62-165, 727-800, 914-925. Replace each Key struct and accessor with `extension FocusedValues { @Entry var readerHasPages: Bool? }`, keeping the doc comments. Callers use key paths, so they do not change. Update docs/architecture/state/reader.md:151. Check that @Entry on FocusedValues builds for the macOS 14 target (the macro back-deploys, but confirm in the first build).

**L07. SentenceWording.ended for the three UI sentence helpers** (#4). P3, low risk, ~12 lines.
ImportProgressWording 252-256, KeyboardShortcutsSettingsView 500-506, PhoneReaderWording ~302-308. Use KeyboardShortcutsSettingsView's rule (keep text ending in . ! ? … 。 ？ ！, else `common.valuePeriod`). This fixes PhoneReaderWording's plain '.' after a Chinese or Japanese full stop. Leave AudioManifestCheck (English by design), PersistenceFailureCenter (trim and empty rule), RemovalWording, and QuitHoldWording.

**L08. TimeFormatting: localized list join, one clock, one byte-size wording** (#7, #154 a-b). P3, low-medium risk, ~25 lines.
- `TimeFormatting.spoken` (DocumentContent.swift 547-570) joins with a hard-coded ", ". Join with `.list(type: .and, width: .narrow)` in the interface locale, as AudioEditWording (22-38) does. English output is unchanged. Do not share the split: AudioEditWording keeps fractional seconds.
- Add `TimeFormatting.clock(wholeSeconds:)` for format(_:) and AudioPlaybackService.durationString (1831-1841). durationString's bounded '0:00' rule stays distinct from format's 'Unknown'.
- One `ByteSizeWording.size(_:)` in place of the four `size(_ bytes:)` wrappers (ImportProgressWording 77, ArchiveEntryReader 103, SpeechExportError 73, StorageDestinationAssessment 467). Check each one's ByteCountFormatter options first: ImportProgressWording adds a flag.

**L09. interfaceFormatted(fractionDigits:) for six number formatters** (#9). P3, low risk, ~4 lines.
Add it beside the existing helpers in InterfaceFormatting.swift, with a percent variant. Sites: CountWording 115, ReaderTimeWording 114, BookSearchView 235 and 802, AudioEditWording 64, SpeechRefusalReport 558.

**L10. Bug: AudioEditWording reads the stale Locale.current** (#8). See [Bugs found](#bugs-found).

**L11. Models: compute once, not per call** (#10, #11, #12, #15). P3, low risk, ~5 lines.
- BookContentIndex 176-178, 316-326: resolve `canonicalPath(of: audioBaseURL.path)` once before the chapter loop. Leave the placeholder string (about 1 MB for a 30-hour book).
- AudioBuiltInFilter 30-34: `static let names = specs.keys.sorted()`, plus a test that each name parses.
- BrailleTableCatalog 447-481: hoist `languages` out of the fixpoint loop and share it with twinTargets.
- SettingsPolicy 536-542 reads the system sound folder once per soundEffectAssignments entry. Add `SoundEffectService.systemSounds` (a static let; the /System folder cannot change while the app runs).

**L12. LibraryComparison: Set lookups and a row dictionary** (#16, #19). P2, low risk.
LibraryComparison.swift 404-455: use `Set(bookIDs)` in `differences`, and a once-built `[UUID: Book]` (feed items skipped) for `name(of:)`, which today filters libraryBooks per call. 171-185: `differences.count { ... }` in place of `filter {}.count`.

**L13. LibraryViewFilterEvaluator: one feedPredicate** (#20). P3, low risk, ~5 lines.
174-201: a private `feedPredicate(...) -> ((Feed) -> Bool)?` shared by `feeds` and `listsAnyFeed`. Keep both signatures.

**L14. One CommonWording for the shared common.* words** (#13, #129, #138). P2, medium risk, ~200-250 lines.
`common.cancel` alone is defined in 29 places. git grep finds 550 `line("common.` calls in 129 files, many of them inside per-feature getters that only forward one common key (`cancelTitle`, `doneTitle`, `saveTitle`, and so on).
Add `enum CommonWording` in TextMouth/Models with one static per shared ID (cancel, ok, close, save, done, delete, apply, rename, edit, stop) and one general `// Translators:` note each. Go ID by ID. Delete the pure forwarders (including TranscriptCleanupWording.cancelTitle) and point the callers at CommonWording. Keep a getter only where the English differs or the key is not common.*. Leave protection.cancel. Check with Scripts/l10n (extract, todo, status) that each ID has one definition and the notes output changes only by the merged note. Update the tests that name the old wrappers.
The audit's 500-line estimate counts every call; the deletable getters are about half that.

**L15. Fold EntryKey and ShortcutJSONKey into AnyCodingKey** (#14, #25). P3, low risk, ~30 lines.
UnknownKeys.swift 143-163, LenientFields.swift 232-246, ShortcutEdits.swift 713-740. Delete LenientFields' private EntryKey (identical) and use AnyCodingKey. Make ShortcutJSONKey a typealias, or rename its uses, with `.keys`, `.worksIn`, and `comparableName` in an `extension AnyCodingKey`. Make AnyCodingKey Equatable.
The two audits disagreed on LibraryViewFileKey (LibraryViewDefinition.swift 522-545). Leave it: it carries a real intValue for array indexes in log paths, and AnyCodingKey's documented contract is "members are named by text, never by position" (UnknownKeys.swift 148-162, checked). Folding it in would change that contract. If it is folded later, check StoredValueRepair's path text and the known-duplication note.

## Parsers

**L16. One bounds-checked endian integer reader** (#21, #34, #57, #95). P3, medium risk, ~30 lines.
New `TextMouth/Parsers/ByteReading.swift` with a generic `littleEndian<T: FixedWidthInteger & UnsignedInteger>(at:as:) -> T?` and `bigEndian` on `[UInt8]`, nil on a short read, overflow-safe (`count - index >= size`, OggHeaderReader's form, 181-192).
Fold into it: OwnAudioLittleEndian.uint16/uint32 (OwnAudioSource 186-206, ~50 calls; keep them as one-line forwards), PackContainer's fileprivate littleEndian<T> (244-248; it reads UnsafeRawBufferPointer, so either keep it or give the helper a buffer overload), Nero's two readers (NeroChapterReader 186-197), FLAC's (FLACCueSheetReader 247-256), FFmpegContainer.littleEndian(count:) (249-256).
ZipCentralDirectory declares a module-wide `[UInt8].u16/u32/u64` (205-225) that traps on a short read. Rename it or route it through the checked reader with a force unwrap, so the names cannot collide.
Keep CompoundFile's, KFXView's and MOBIView's throwing wrappers, with their 'what' messages and overflow rules; they may call the helper. Keep every bounds check as strict as it is: these parsers read untrusted files. One parser per commit, with its tests.

**L17. One `holds(_:at:)` signature test for the audio sniffers** (#22). P3, low risk, ~12 lines.
Make OwnAudioLittleEndian.holds (OwnAudioSource 200-205) an `Array<UInt8>` extension in ByteReading.swift. Delete AudioContentSniffer.text(in:at:is:) (178-226) and FFmpegContainer.ascii(in:at:is:) (74-120), which copy the slice and are not overflow-safe. Use it for `starts(with: Array("X".utf8))` and in FLACCueSheetReader 157-164. Keep starts(with:) for the two checks with trailing bytes.

**L18. One checked byte window for MOBI and KFX** (#28). P2, medium risk, ~40 lines.
MOBIPalmDatabase.swift 1-110, KFXView.swift 1-91. `struct ByteWindow<Storage: RandomAccessCollection>` with a stored byte order and one private `unsigned(offset,width,what)`. MOBIView and KFXView become typealiases plus small extensions for their extras. Rename KFXView.slice to window. Leave CompoundFile and ZipCentralDirectory alone.

**L19. One CRC-32 table** (#35, #51, #56). P3, low risk, ~8 lines.
ZipDecryptor 165-170 and OwnAudioSource 209-228 build the same reflected 0xEDB88320 table. Make one `enum CRC32 { static let table; static func step(_:_:) }` in a new Parsers/CRC32.swift. ZipCryptoKeys.step and OwnAudioCRC32.checksum both use it (keep checksum's signature; tests pin 0xCBF43926).
One audit proposed zlib's crc32 instead. Nothing in the app imports zlib today, and ZipCrypto's key update needs the raw table step, so the shared table is the simpler change.

**L20. One `lowercaseHex` for the eleven digest formatters** (#27, #41, #81, #149). P2, low risk, ~10 lines.
Sites: FileDigest 39, DAISYParser+PackageInventory 366, BardBraillePackage 299, TextCacheFingerprint 418, BrailleTableUnpacker 154, FeedItem 484, AudioFilterProcessor 113, FeedNetwork 334, FeedDownloadManager 1259, StoreBackup 85, SpeechExportStore 313.
Add `extension Sequence where Element == UInt8 { var lowercaseHex: String }` in FileDigest.swift, from a 16-entry table and String(decoding:as:). On Sequence, so `digest.prefix(16).lowercaseHex` works. %02x and %02hhx agree for UInt8, so stored names, cache keys and sync manifests do not change. One test pins SHA-256 of "abc", an MD5, and 0x00-0xFF against the old String(format:). An optional `FileDigest.sha256Hex(of: Data)`. Do not fold DAISY's and Bard's in-memory hashes into FileDigest's file streaming.

**L21. One `whitespaceCollapsed` for about 20 copies** (#31, #32, #148, #156, #157). P2, low risk, ~45 lines.
Add `extension StringProtocol { var whitespaceCollapsed: String }` (split on isWhitespace, join with one space) in ParserUtilities.swift.
- Delete the private wrappers: DTBookHeadParser.collapsed (117-119), KFXMetadata.cleaned (92-94), MarkdownPageMarker.collapsingWhitespace (232-234), RTFSizeHeadings.collapsedLabel (156-158), SSMLReader.collapsed (263-265), NCCParser.normalizedWhitespace (195-198).
- Inline sites: EPUBParser+Navigation 815, KF8Book 243 and 693, KFXNavigation 151, ODTContentReader 226, BrailleTitlePage 162, WordDocumentSummary 104, TranscriptEdit 86 and 135, TranscriptTextBuilder 210, TranscriptTextLoader 500.
- DAISYParser.inlineWords (1028-1029, once per SMIL fragment) uses a regex; use the helper.
- MarkdownPageMarker.normalized (230-262, 287-291) repeats the collapse by hand; rewrite it over the helper and delete its private isWhitespace(Character). Its tests must give the same keys for NBSP, \r\n and U+2028.
- Keep as one-line forwards: SpeechExportWording.oneLine and TranscriptCleanupRules.singleSpaced (internal API with tests), and TextutilDocumentReader.collapsed (it strips controls first).
- Leave HTMLReadingText.collapsingWhitespace alone: ASCII-only, no trim, mirrors SwiftSoup on purpose. An optional rename to collapsingASCIIWhitespace.
- The normalizeWhitespace forwards belong to L22.

**L22. One ensureBlankLine; drop the normalizeWhitespace forwards** (#23, #148 part). P2, low risk, ~25 lines.
MarkdownMarkerWriter 211-222, DAISYParser+TextExtraction 464-476 and 517-522, DOCXParser+Converter 1024-1034 and 1415-1421. Give MarkdownMarkerWriter.ensureBlankLine DOCX's scalar-based body, and have DOCX and DAISY call it (DAISY then sets lastOutputWasBlock). Delete both private normalizeWhitespace forwards and call ParserUtilities.normalizeMarkdownWhitespace at DAISY 123, 129 and DOCX 337, 343. Run the HTML converter and braille reader tests too, which share the function. The only behaviour change: Markdown ending in CR LF, where the scalar form is correct.

**L23. One set of DAISY OPF, NCX and NCC finders** (#24). P2, low risk, ~15 lines.
Add `nccPath(in:)`, `opfPath(in:)`, `ncxPath(in:)` beside DAISYParser.isNCCFileName. Use them at DAISYParser 563-572, 594, 744, 765-767, 1066-1068; DAISYParser+Audio 344, 350, 392-394; DAISYParser+PackageInventory 16-18; FileImportService 2898-2901. NCC tests the last path component everywhere, which fixes a mismatch: today 'xncc.html' counts as an NCC when extracting text but not when detecting the version.

**L24. Shared ASCII subtag predicates for the two language-tag checks** (#26). P3, low risk, ~8 lines.
TranscriptionLanguage 62-75, ExportDocument 172-215. A small StringProtocol extension (isASCIILetters, isASCIIAlphanumerics). Keep the two validators apart: they accept different sets on purpose.

**L25. Kindle readers: stop building byte arrays per tag** (#29, #39, #40). P1, low risk, ~4 lines.
- MOBIMarkup 107-113, 362-367: hasPrefix allocates two arrays per tag. Use a static `commentOpen` and a slice compare; delete hasPrefix.
- KF8Book 320-321, 382-383, 447-452, 477, 494, 558, 624, 651, 681-683, 701-702: hoist kindle:pos:, kindle:flow:, <svg, calibre_pb_, </p, <title, </title, href, src, type and id to static lets; attribute(_:in:tag:) and find(_:in:from:) take [UInt8].
- KF8Book 486-490 decodes a String to find 'svg'; search the bytes case-insensitively instead. Do not use find(), whose name-end rule rejects 'svg+xml'.

**L26. Use Ascii for the private byte-class copies** (#30, #42, #48). P2, low risk, ~45 lines.
Delete MOBIMarkup's four private helpers (369-383) and KF8Book.lower; call Ascii.lowercased, isLetter, isDigit, isTagSpace (MarkupScanner 846-881). Add `Ascii.hexValue(_:) -> UInt8?` and delete MarkdownPageMarker's (362-370) and RTFTokenizer's (74-82) copies; keep MarkdownPageMarker's uppercase escapes. Replace the private digit, letter and space-or-tab tests in RTFTokenizer 64-82, PlainTextLines 101-104 and TimedTextMarkup 122-131; ParserUtilities.digitValue (259-273) becomes a wrapper over hexValue. Use the existing Ascii enum rather than a new ASCIIByte enum. Leave TextutilFieldCodes. Whole-module optimization inlines these, so the RTF tokenizer keeps its speed.

**L27. One set of XML whitespace and forbidden-character predicates** (#45, #82, #30 part). P3, low risk, ~20 lines.
Make XMLEscaping.isForbidden (84-92) internal and add `XMLEscaping.isWhitespace` for UInt8 and Unicode.Scalar (0x20, 0x09, 0x0A, 0x0D). Delete the private copies in FeedParser 270-273, FeedOPML 148-151, PackageSAXParser 144-147, PortableXMLBuilder 236-245, and use the same test at KF8Book 387 and 657, DOCXParser+SAXParser 74-77 and XMLInputGuard 449 (one audit proposed `Ascii.isXMLSpace` for those; one helper serves both). Not isTagSpace, which adds 0x0C. Keep both control rules: the builder drops VT and FF, the escaper writes a space.

**L28. Route the private XML and HTML escapers through XMLEscaping** (#44, #147). P2, medium risk, ~40 lines.
- BrailleFileWriter.escaped (214-234) and MOBIBook's three-pass replace (401-405) become XMLEscaping.text.
- WordDocumentHTMLWriter.escaped (802-808) and KFXInlineText.escaped (38-58) become XMLEscaping.markup.
- Keep WordHTMLWriter.append(_:to:) (793-800), which runs once per scalar; or add `XMLEscaping.appendMarkup(_ scalar:, to:)` sharing the table.
- PronunciationLexicon.escaped (181-203): XMLEscaping.markup (attributes are double-quoted, so no &apos; needed).
- FeedTextConverter.escaped (142-148) has 10 callers; optional.
Differences each caller's tests must accept: VT and FF become a space instead of being dropped, and KFX and Word gain forbidden-character dropping.

**L29. Share the 'insert a start heading' tail of the EPUB and MOBI chapter builders** (#33). P3, low risk, ~6 lines.
EPUBParser+Navigation 375-388, MOBIParser 219-229. `PreparedChapter.withStartHeading(markdown:chapter:startTitle:fallbackTitle:)`. Each caller keeps its own empty guard.

**L30. One URL-scheme sniffer for M3U and DAISY** (#36). P3, low risk, ~8 lines.
M3UPlaylist 350-363, DAISYParser+PackageInventory 428-438. `ParserUtilities.urlScheme(of:minimumLength:)`; M3U passes 2. Tests: `C:\x` (nil with 2, "c" with 1), `a+b:c`, `1abc:` (nil).

**L33. Move the Parsers' and Services' test-only members into the test target** (#38, #69, #79, #96, #105). P3, low risk, ~75 lines.
- Delete `KFXContainer.rawBytes(of:)` (210-213); its test uses payload(of:). Optionally rewrite DOCXStyles' four test-only lists (DOCXParser+Styles 46-57) against the *Hiding forms. Keep the documented test entry points.
- `AudioPlaybackService.getDuration(of:)` (1842-1854): no production caller (AGENT-NOTES-2026-10-04 already says to remove it). Move to a test extension; update docs/architecture/state/media-playback.md 281, 285.
- Braille: the [BrailleBlock] overloads of pages/brf/pef (BrailleDocumentWriter 135-142, 254-257, 275-284) and `BrailleExportBlocks.blocks(of:)` (BrailleExportWriters 26-28) move to a test extension. In BrailleTranslator, default `checksMacTable: Bool = true` and delete the two forwarding overloads (336-348, 390-399, 406-418).
- MarkdownCacheService.generateCache, extractedMarkdown, generateCacheAndStampVersion, deleteCache (99-105, 384-387, 437-446, 598-604) and ReadingStatsService.dateKey (771-776) move to a test extension. Keep the hooks that read private state (OggHeaderReader.streamStartOffset, SoundEffectService.isPlayUnderWay, SleepTimerRegistry.isRetaining, PersistenceFailureCenter.waitForRetriesKeptForStorageWork).
- Delete `TranscriptPairing.transcriptFile(forTrack:)` (79-83); its 8 test calls use `foundFile(forTrack:)?.url`. Keep TextTransformation.toModifiedOffset.

**L34. One size-and-weight census for RTF, Word and textutil headings** (#43). P2, low risk, ~60 lines.
RTFSizeHeadings 32-108, WordDocumentHeadingGuess 7-85, TextutilHTMLStructure 251-283 and 305-345. Make WordCharacterCensus generic (`SizeCensus<Size: Hashable & Comparable>`), with the tie-break written for Comparable, and WordHeadingGuess.levels generic. Each file keeps its counting loop and its candidate filter. The textutil census counts with RTFSizeHeadings.nonWhitespaceCharacterCount.

**L35. One ID3v2 header-length helper** (#46). P3, low risk, ~15 lines.
OwnAudioSource 231-242, AudioContentSniffer 304-317, FLACCueSheetReader 154-166, beside MP3Tag.synchsafe (206-209). `ID3v2Header.length(in:at:) -> Int?`; reject a size byte with its top bit set, as the sniffer does.

**L36. Word and RTF writers: one Windows-1252 table and one page-break span** (#47, #49). P3, low risk, ~14 lines.
TextFileDecoder 993-998 already holds the 0x80-0x9F table; make it internal and delete WordDocumentPieces.windows1252Upper (353-364). Add `TextutilPageBreaks.pageBreakSpan(_:)` for RTFHTMLWriter 46-49 and WordDocumentHTMLWriter 780-782. Leave pageBreakElement and the list state machines.

**L38. Compile fixed regexes once** (#50, #162 b). P3, low risk.
Static `NSRegularExpression` constants, as SpeechMarkupGuard.swift:125 already does, for TextutilHTMLStructure 397-399 and 445-454, TextFileDecoder 899-918 (pass the expression to firstCapture), and FileImportService.sourcePattern (288-290).

**L39. WavPackHeader.maximumBlockBytes is unused; the check repeats its literal** (#52). P3, low risk.
WavPackBlock 72-73, 105-107. Compare against the constant. No behaviour change.

## iPhone and shared settings

**L40. Speed and pitch ranges and the pitch step from SettingsPolicy** (#53). P2, low risk, ~6 lines.
SettingsPolicy 373-379 holds 50...650 and 0.5...2.0, but PhoneVoiceModel 187-193, ReaderView 964 and 995, and SettingsView 212 and 239 restate them, and a 0.1 pitch step appears five times (PhoneVoiceModel, PhoneExportOffer 274, SpeechExportOptionsView 36, SettingsView, ReaderView). Add `SettingsPolicy.pitchStep` and read the ranges from the policy. Check that NumericSettingRule.range is ClosedRange<Double> for Slider's `in:`.

**L41. iPhone: PhoneChoiceRow and one choiceSheet helper** (#54, #71). P3, low risk, ~45 lines.
- `PhoneChoiceRow` beside PhoneValueRow in PhoneTextStyle.swift, for PhoneBrailleExportRows 80-93, PhoneSpeechExportRows 55-64, PhoneExportSheet 367-382, PhoneSettingsView 237-252. Takes name, accessibilityLabel (defaults to name; Settings passes row.label), value, hint, isDisabled, action. Each site keeps its own .accessibilityFocused and .id.
- PhoneSettingsView.sheet(for:) 372-465: a `choiceSheet` helper for the eight plain cases. Leave interfaceLanguage (applied on dismiss) and brailleTable (groups).

**L42. One adjustable-stepper accessibility modifier** (#55). P3, low risk, ~15 lines.
Generalize PhoneSettingsView's SteppedAdjustment (690-722) into `.adjustableElement(label:value:hint:isEnabled:step:)` in a file both apps build, and use it in PhoneBrailleExportRows 99-120 and SyncSpaceControls 39-50.

**L43. iPhone library and reader views: small helpers** (#59, #72). P3, low risk, ~18 lines.
- PhoneLibraryView 377-402: one `exportSheet(_ books:)` for the two export cases. Optional `openAndShow(_:)` for 487-503.
- PhoneReaderView: `openSheet(of:from:)` (the opener is separate, because Book Actions sets `.bookActions`) at 251-267 and 296-309; one AnyLayout (VStack at accessibility sizes, HStack otherwise) for playRow and each of gridRows (160-191). VoiceOver order is unchanged because `grid` is `gridRows.flatMap { $0 }` (PhoneReaderState 67). Check the VStack spacing.

**L44. iPhone models: test-only members and the sleep timer value computed twice** (#60). P2, low risk, ~12 lines.
PhoneReaderControls (~93) builds the sleep timer value inline, and the test-only PhoneSleepTimerModel.readerValue/offValue (85-95) repeats it. Keep one. Delete PhoneSleepTimerVocabulary.pausePlaybackAfter (36-37) and its test row (PhoneSleepTimerModelTests 124). Keep voiceOverOrder (a documented, tested spec) and the one-line inspection properties.

**L45. PhoneSession: one closeOnScreen helper** (#61). P3, medium risk, ~4 lines.
PhoneSession 360-418. `closeOnScreen(_:bringingForward:)` for leaveReader and closeBook. The branches differ in the order of close and setCurrent(nil); keep each order unless it is shown not to matter.

**L46. PhoneFocusPolicy.refocus for the sleep, nil, yield, set pattern** (#153). P3, low risk, ~25 lines.
PhoneVoiceSheet 299-305, PhoneSleepTimerSheet 214-219, PhoneBookmarksSheet 228-235 and 350-355, PhoneHeadingsSheet 142-147, PhoneExportSheet 569-600, PhoneListFocus+iOS 17-22. Leave PhoneSearchSheet, PhoneGoToSheet and PhoneSpeechRefusalSheet (focus ticket, Bool states). Keep settleDelay and screenChangedDelay apart.

## Mac services and audio

**L47. One rule-driven orphan-process sweep** (#62). P2, low risk, ~55 lines.
OrphanedConversionSweep 58-232 and +Textutil 64-168. The afconvert, afinfo and textutil sweeps are the same filter-and-SIGKILL loop, the same leftover-file removal and the same background runner. One `SweepRule`, one shouldKill, one kill loop, one removeLeftovers, one runInBackground. Keep every internal name as a one-line wrapper (tests and launch code call them).

**L48. One accessibility-tree search for the two VoiceOver focus triggers** (#63). P2, low risk, ~60 lines.
VoiceOverFocus 326-411 and 668-750. findElementByIdentifier and accessibilityLabel(for:) are identical; findFirstInteractiveElement differs only in its predicate. A file-private `AccessibilityTreeSearch` with children, label, role and `first(in:where:)`. Pick one children lookup (perform, like the other getters) and run the hosted focus tests. Keep the two predicates and the per-class pendingWork tables.

**L49. BookTextEditor and BookManifestEditor: shared session plumbing** (#64, #75). P3, medium risk, ~40 lines. Optional.
Only endAll, appBecameActive and checkEveryBook (BookTextEditor 250-345, BookManifestEditor 88-200) are identical; a small protocol extension can supply them. Below them, a generic locked `EditSessionRegistry<Session>` for BookTextEditing 245-310 and BookManifestEditing 560-615, with the text sessions' oldText discards done by the caller outside the lock. Keep begin, check, end and edit per editor.

**L50. FFmpeg.run is the only bare Process with no watchdog** (#65). P2, medium risk, ~25 lines. Hardening, not a seen failure.
FFmpeg.swift 185-232. No time, memory or CPU limit, no reaper, SIGTERM only on cancel. WatchedProcess.runWatched sends stderr to the null device (452), and ffmpeg reports errors on stderr, so first give runWatched an optional stderr capture (capped at about 64 KB). Then use WatchedProcess with output growth as progress, a stall limit, and a time limit scaled from the input duration (a fixed one would kill long renders). Map the outcomes to ffmpegMissing and ffmpegFailed. Inline locateProgram (42-53) into locate() and drop the redundant stat.

**L51. extractFullMetadata: one tag-copy helper and one string loader** (#66). P3, low risk, ~15 lines.
AudioPlaybackService 1741-1820. A `fillTags(...)` for the Ogg and OwnAudio branches, and a local `string(_ id:) async` for the AVFoundation branch.

**L52. AudioEngineService: one interpolation for frame and character offsets** (#67). P3, low risk, ~14 lines.
1942-1979. One `interpolate(_:key:value:)` with closures. The clamp stays in charOffsetForFrame. The audit's drift claim was wrong: both truncate toward zero today. 22 test references cover it.

**L53. MenuVisibilityManager.startObserving: table-drive five observers** (#68). P3, low risk, ~22 lines.
162-236. A table of (name, deferred) with the timing comments on each row. Keep languageChanged separate.

**L54. AudioEditError.osStatus and check(_:)** (#70). P3, low risk, ~5 lines.
Move OwnAudioConverter.osFailure (343-345) to AudioEditError and use it at AudioEditRenderer 425, 451, 453, 476, 879, 1109, 1120, 1131, 1156 and +MP3 147. Consistency more than lines.

## Services

**L55. Small POSIX helpers** (#74). P3, low risk, ~30 lines.
(a) `POSIXError(errno:)` for the seven hand-written sites (BookExportService 1648-1652 and its posixError, DataDirectoryMigrator 737, SavedFile 150, ArchiveExtraction 330, TranscriptInstallation 390, WatchedProcess 612, 619). (b) One `renameWithoutReplacing` (ImportAudioConverter 1180-1185) for BookExportService's injected default (1760-1788). (c) `FileIdentity.init?(itemAt:)` (lstat) and `init?(descriptor:)` (fstat) on the shared FileIdentity (LegacyBookMigration 66-88), replacing BookExportService.ItemIdentity (1803-1806) and LibraryIndexQuarantine's private copy (156-172). Leave ReadingTextCache.ContentFileIdentity.

**L56. FeedCenter: two small repeats** (#76, #77). P3, low risk, ~5 lines.
FeedCenter+Sync 68-78: use `subscribedFeed(at:)` in addSyncedFeed. Optional `refreshSoon(_:)` for the two identical Task lines (77-78, 128-129). FeedCenter 976-1000: one `countedIDs(of:in:memo:)` for comingBack and retryCountedPutOffDownloads. No Set in applySync (tens of feeds, once per merge).

**L57. Export's audioFiles(in:) via AudioBookParser.trackPaths** (#78). P3, medium risk, ~5 lines.
BookExportService 427, 644-650. Gains consistency (no __MACOSX, no followed symlinks). Keep regularFiles(in:) (652-662, used at 913 and 969). Check errors under MaintenanceFileAccess.read and the dataless-download refusal, and that the export tests' track lists do not change.

**L58. One Int zero-padding helper** (#80). P3, low risk, ~10 lines.
BookExportService 636, ChapterListWriters 174-177, TimedTextWriters 225-230, BrailleTablePack 191, BrailleFileReader 368, ListeningDays 117, MP3Tag 41. `Int.zeroPadded(toDigits:)`, not String(format:) (the codebase avoids it for locale reasons, SleepTimerService 1282).

**L59. One staging prelude for the eight imports** (#84). P2, low risk, ~45 lines.
FileImportService 1166-1178, 1630-1641, 1759-1770, 1864-1875, 2881-2892, 3058-3069; +CueSheets 58-69; +Recording 35-46. `beginStaging(&run, title:author:folderPath:) -> (staging, bookID, dateAdded)`. The `defer { staging.discard() }` stays at each site. Leave FeedEpisodeImporter:241.

**L60. FeedStore.updateItem copies and compares the whole feed record** (#86). P2, medium risk.
FeedStore 368-387. Copy only the item, write it back in place, and write the file only when the item's durable form changed. Add a FeedItem-level `durable` and use it in FeedRecord.durable (Feed.swift 288-294). Test that a progress-only change writes nothing and a played-date change writes once.

**L61. Request.matches and one FeedStore item lookup** (#87). P3, low risk, ~12 lines.
FeedDownloadManager 339-758 (about ten sites); FeedStore 200-220 (item(downloadedAs:), item(linkedTo:)).

**L62. Library maintenance: prints to DiagnosticLog; one duplicate call** (#88, #89). P2, low risk.
FileImportService 3507, 3531, 3537, 3616, 3621, 3994 and LibraryPersistenceService 1476 print failures that reach no log; use DiagnosticLog.event with stable names. Delete the print at LibraryPersistenceService 390 (that failure already reaches failureCenter). Delete the repeated `ensureDirectoryStructure()` at 498 (its only caller ran it at 468).

**L63. md5Hash through FileDigest** (#90). P3, low risk, ~18 lines.
FileImportService 2818-2844: `FileDigest.hex(of:using: Insecure.MD5.self)`. Delete the closure variant and point StagedImportTests:598 at FileDigest's seam.

**L64. Log helpers: Error.logSummary and UUID.logTag** (#91, #92). P2, low risk, ~55 lines.
- 20 sites build `"\(ns.domain) \(ns.code)"`, five of them whole describe functions (ReaderWorkingCopy 186-191, RecordingCaptureBackend 300-305 and 549-554, RecordingEncoder 161-165, InterfaceTextOverrides 214-218). One `extension Error { var logSummary }`. Leave LogWriter, TranscriptStore and PhoneAudioSession's describe (different strings). Output byte-for-byte the same.
- About 37 log lines take `uuidString.prefix(8)`. `UUID.logTag` and `Optional<UUID>.logTag` ("none"); delete NowPlayingService.shortOwnerID and shortOptionalOwnerID (1429-1431, 1937-1939) and BookCloudStorageService.traceName (762-766). Leave the file-name uses (RecordingTake 93, TextMouthRuntime 372) and DataDirectoryAvailability 340.

**L65. NowPlayingService: one global-scope CoreAudio address helper** (#93). P3, low risk, ~35 lines.
1482-1496, 1708-1897, inside `#if os(macOS)`. Keep allAudioDeviceIDs' size-then-truncate logic.

**L66. NowPlayingService: one test dispatcher and one owner choice** (#94). P3, medium risk, ~30 lines.
The three public Play, Pause and Toggle entries (1107-1228) are used only by NowPlayingOwnershipTests. The private overloads are shared with performRemoteCommand (996-1029), so they are not duplicates. Add `targetOwner(for:)`, replace the public three with one `dispatchNow(_:isSuppressed:)`, and update the tests. Keep the per-overload handler lookup (an owner can unregister between accept and perform).

**L67. Decide when to retire ListeningDayKeyMigration** (#97). P3, medium risk, ~250 lines. A decision for the user, not a change now.
Landed 2026-10-02 (e34a43a44). Once every stats file (Mac, cloud, old backups) has been opened by 0.6.x, delete ListeningDayKeyMigration.swift, migrateDayKeysIfNeeded and its two call sites (ReadingStatsService 263, 274, 279-308), and their tests. Keep dayKeyVersion and the "legacy:" key handling (move the prefix constant to ListeningDays).

**L68. Bug: RecordingEncoder's append loop can spin if the writer fails** (#98). See [Bugs found](#bugs-found).

**L69. ReaderRequestStore.shared through a protocol requirement** (#99). P3, low risk, ~12 lines.
LibrarySearchJumpRequests 46-55, ReaderAutoplayRequests 37-45, ReadingListOpenRequests 30-38. A `sharedStore` requirement on ReaderRequest and one extension; remove the three private globals.

**L70. Bug: finishedBooks(inYearOf:) ignores userCalendar** (#100). See [Bugs found](#bugs-found).

**L71. Move TranscriptAccuracy's measurement code to the test target** (#101, #162 a). P2, low risk, ~790 lines moved, KB.
Only TranscriptCleanup.swift 135 (foldingApostrophes) and 152 (smallWords) use TranscriptAccuracy in the app. Move those two out, then move the rest (TranscriptAccuracy.swift 1-839) to TextMouthProductionTests as a support file. In the same change, make one `StringProtocol.foldingApostrophes` in Models for both TranscriptAccuracy (40-47) and LeadingArticles.plainApostrophes (356-360; callers 157, 284, TitleTyping 28): the same three characters (U+2019, U+2018, U+02BC), with an early return when none is present. Update docs/architecture/shared-helpers.md and the comment in TranscriptCleanupRules.swift:11.

**L72. TextSubstitutionService: one compile-and-cache helper** (#102). P3, low risk, ~7 lines.
418-425, 575-578, 669-694. Keep the two caches; use invalidateCache(for:) at 577-578.

**L73. StoreBackup.writePointer reuses StoreFetch.write and modified** (#103). P3, low risk, ~4 lines.
StoreBackup 224-243; StoreFetch 42-44, 166-170.

**L74. OffMainWork: runThrowing on run, in its own file** (#106). P3, low risk, ~4 lines.
StorageDestinationAssessment 662-693. About 100 references, so findability is the gain. New file needs xcodegen.

## View models

**L75. LibraryViewModel: dead and test-only methods** (#107, #108). P1, low risk, ~70 lines.
Dead: presentFolderConflict (FolderManagement 351-356), canMoveBookInManualOrder (SortAndOrder 397-405), rebuildToDefault (Migration 1626-1639), totalTimeRemaining with its MARK (2396-2412), updateAudioDuration (BookOperations 928-930). Update the ManualOrderTests:23 comment.
Test-only: rebuildDirectory() (Migration 1551-1563; LibraryIndexRecoveryTests 438-444 switches to rebuildDirectoryReturningOutcome), and updateWordCounts on the view model and Library (BookOperations 920-926, Library 1091-1095; drop LibraryOnlyRemovalTests:328).

**L76. Library: one index by ID for moved rows** (#109, #160). P3, low risk, ~8 lines.
FeedDownloadReturn 254-259, FeedItemMove 330-337, MoveToLibrary 193-201 each search for each moved row. `Library.adoptFileLocations(of:) -> [UUID]` builds the index once and returns the feed IDs to keep. Test that MoveToLibrary keeps the feed's index when the row has no link. Leave FileImportService:3954.

**L77. applyFolderChanges: one row index and one held-path set** (#121, #159). P3, low risk.
LibraryViewModel+Sync 352-381. Build both before the loop and add appended folders to the set, so a later book sees them.

**L78. Bookmark mutators re-spell updateBook's save tail** (#110). P3, low risk, ~10 lines.
LibraryViewModel+Bookmarks 15-50. A `persistBook(id:)`; updateBookmarkLabel via updateBook; bookmarksForBook via bookByID.

**L79. Progress models: one QuarterTracker** (#111, #112). P3, low risk, ~9 lines.
ImportProgress 361-379, FeedDownloadProgress 421-425, DataDirectoryMoveProgress 113-117. A tested `QuarterTracker`; in ImportProgress, build the words once and keep only the priority per platform.

**L80. Export: resolve the conversion once per kind** (#113). P3, medium risk, ~10 lines.
BookExportModel 684-735. A private SelectedConversion enum; label(for:) and hint(for:) switch over it. Existing tests unchanged.

**L81. Reader navigation: two chapter-hop helpers and two drivers** (#114, #115). P2, low risk, ~35 lines.
ReaderViewModel+Navigation 398-512. nextNonBlankChapter and previousNonBlankChapter (blank tested with `allSatisfy(\.isWhitespace)`, no trimmed copy), then moveForward and moveBackward drivers; each public command is one line. Leave the scanners.

**L82. One normalizedPlace for skipByTime and skipCharacters** (#116). P2, low risk, ~14 lines.
756-772 and 822-838. A static, unit-tested function for the chapter-crossing offset walk.

**L83. timeEstimateForHeading reuses estimatedCharsInHeading** (#117). P1, low risk, ~10 lines.
ReaderViewModel 1131-1157; WhereAmI 776-787.

**L84. One audioSeekTime; delete relativeCharacterOffset** (#118). P2, low risk, ~12 lines.
Navigation 863-864, 979-980, Playback 2512-2513 via AudioLayout.absoluteSeekTime. Delete relativeCharacterOffset (Playback 2245-2270) and its three assertions; the time callback cannot use it.

**L85. Feed succession: one itemsBeyond helper** (#120). P3, low risk, ~6 lines.
Succession 51-85, SortAndOrder 263-275. Keep the two item sources.

**L86. One clearDisplayedPlace for the display refresh** (#122). P3, low risk, ~5 lines.
ReaderViewModel 2181-2198.

**L87. SettingsViewModel: one broadcast(_:) and a table of plain Bool preferences** (#123, #124). P3, medium risk for the table, ~20 lines.
Replace the three broadcast wrappers (1355-1365) at 11 sites. Table-drive only the Bool preferences that round-trip unchanged in writeServicePreferences and adoptServicePreferences (1152-1310); leave everything with a rule, conversion or side effect. Add a write-then-adopt test for each entry.

## Views

**L88. Bug: feed-item Book Info labels are English** (#125). See [Bugs found](#bugs-found).

**L89. Folder destination sheets: shared options, one sheet** (#126, #127, #131 part). P2, low risk, ~55 lines.
LibrarySheetViews 723-732, 1251-1411. Both validDestinations hand-roll LibraryFolderOption.options. Use it with `Library.isPath(_:inTreeAt:)`. The move sheet's depth rule (1276) checks only the destination's depth + 1, not the moved subtree's height, so it offers destinations that Library then refuses with tooDeep (Library.swift 992, checked). Use destination depth + subtree height. Then fold the two sheets into one private FolderDestinationSheet, keeping both public names.

**L90. Listening controls: ContinuationPicker and SpokenCheckbox** (#128, #18 part). P2, low risk, ~45 lines.
FeedInfoSheet 427-474, FolderSettingsSheet 177-221, ReadingListOptionsBar ~45-90. Use `$model.x` for plain bindings. FeedInfoSheet and FolderSettingsSheet copy NextBookWindowRule.choiceIsAvailable (NextBookWindow 131-135) inline; call it.

**L91. Feed wording: no DateFormatter per date** (#130, #154 c). P3, low risk, ~5 lines.
FeedLibraryWording 196-216, 266-273. Date.FormatStyle for .long and .short; a cached formatter for the template formats. The tests that pin date strings must still pass.

**L92. Feed folder search: case-insensitive range, no lowercasing per item** (#132). P3, low risk.
FeedLibraryPresentation 515, 556-564.

**L93. One window-command routing entry and an onWindowCommand modifier** (#146, #133, #134). P2, medium risk, ~110 lines.
ReaderViewModel.isTargetedNotification (1281-1288), ReaderBookCommands.takesCommand (284-292) and ReaderView.shouldAcceptPanelCommand (672-678) are identical; AudioEditorModel 331-335 and LibraryView 1853-1861 are close. Add `WindowCommandRouting.accepts(_:hostWindow:)` and a `.onWindowCommand(_:hostWindow:perform:)` modifier. Use it for the 11 blocks in ReaderBookCommands 104-147 and the 5 in ReaderPanelCommands (620-679), and add `currentBook` for the 9 lookups (194-283). Keep takingCommands as its own step for the type checker (board #829). Book Info (658-666) routes by an older rule: move it to the shared rule but keep `panels.bookInfo = true`, not a toggle, so an open editor with edits is never closed. LibraryView's 20 subscriptions and its four-Bool overload (7-19) are a later step.

**L94. ReaderViewModel: one helper for the 22 targeted-command sinks** (#145). P1, low risk, ~85 lines.
ReaderViewModel 1339-1499. `onTargetedCommand(_ names: Notification.Name..., perform:)` merging the publishers (for the whereAmI and speakInfo pairs). Leave didBecomeActive, restartSleepTimer, the settings sinks and continueToNextBook. Uses L93's accepts once it lands.

**L95. One NSSavePanel.present(on:completion:)** (#135). P2, low risk, ~40 lines.
StorageSettingsView 983-1018, TranscriptionPresentation 355-359, OPMLImportSheet 354 and 416, ContentView 543, SyncSettingsSection 168, BookExportModel 1157, InterfaceTextEditing 80. In StorageSettingsView, fold chooseFolderToCompare and chooseFolder. Check each site's fallback first.

**L96. View style modifiers: secondaryCaption, SettingHint, sectionHeading** (#136, #137). P2, low risk, ~175 lines.
96 caption-plus-secondary pairs and 40 headline-plus-isHeader pairs in Views/. New Views/ViewStyles.swift with `secondaryCaption(wraps:)`, `SettingHint(_:)` (eye-only, accessibilityHidden), and `sectionHeading(_ font:)`. Keep exactly `.secondary` so the iPhone build of shared views looks the same. The isHeader trait must stay on every heading.

**L97. Split MetadataEditorView into shared chrome and two editors** (#139). P3, medium risk, ~40 lines.
MetadataEditorView 16-215, 363; call sites ReaderView 583-600, LibraryView 2284-2330. Keep seeding @State only in init.

**L98. Settings: $model.prop bindings and one redundant wrapper** (#141, #144). P2, low risk, ~37 lines.
SettingsView 512-594 (six literals with misleading comments), AudioEditingSettingsSection 259-299, TranscriptionSettingsSection 121-143. Leave the bindings that call methods. Inline SubstitutionRuleEditorView.replacementHint (604, 693).

**L99. UnlabeledStepper for the empty-label stepper recipe** (#142). P3, low risk, ~25 lines.
SettingsView 355-366 and 478-486, KeyboardShortcutsSettingsView 115-127, FeedThresholdControl 198-205, BrailleExportOptionsView 491-496, SleepTimerView 229-238. The explanation (board #121, FR35) is written once.

**L100. Bug: Duplicate Finder's ISBN cache goes stale** (#143). See [Bugs found](#bugs-found).

## Across the app

**L101. One XMLParser factory for untrusted input** (#150). P3, low risk, ~25 lines.
13 `XMLParser(data:)` sites (BrailleFileReader 780 and 810, OfficeCryptoDecryptor 147, PLSAndXSPFPlaylist 79, PackageSAXParser 85, PortableXMLBuilder 328, PronunciationLexicon 80, TextutilSourceCheck 206, XMLDocumentSniffer 86, AudioFileInfo 137, FeedOPML 232, FeedParser 310, FileImportService 257). `XMLParser.untrusted(_:delegate:namespaces:)` in XMLInputGuard.swift sets shouldResolveExternalEntities = false and carries the security comment once. Keep each site's XMLInputGuard check.

**L102. JSON coders: one factory and shared sync coders** (#152, #158). P3, low risk, ~40 lines.
`StoredJSON.encoder(_:isoDates:)` and `decoder(isoDates:)` (LibraryIdentity 103-116, LibrarySessionLease 459-474, MarkdownHeadingAnnotation 24, and the other stores). Pass each store's current formatting exactly; normalizing would change on-disk and sync bytes and their hashes. SyncValueCoding 9-36 builds a fresh encoder and decoder for every value; hold one of each as static lets, as BookInfo and BookOrigin do.

**L103. Locks: withLock and OSAllocatedUnfairLock<State>** (#155). P3, medium risk, ~60 lines.
23 NSLock declarations and 68 .lock() calls. First turn lock/defer-unlock into `withLock`. Then the single-value boxes (RenderResultBox in SpeechService 8-23, AudioPlaybackGeneration and AudioSeekGate in AudioPlaybackService 11-75) hold an `OSAllocatedUnfairLock<State>` and drop `@unchecked Sendable`. Not Mutex (needs macOS 15; the Mac target is 14.0). AsyncBridge.Outcome (250-310) has a non-Sendable Value: uncheckedState or leave it. Leave AudioEngineService.renderLock. One file per commit.

**Not filed: SyncProjection.forget** (#161). Real, but the verdict is to leave it: forget scans every value key per removal mark (SyncProjection 226-262), and batching removals would break the entry order. Build an owner index only if a large-removal sync is measured slow.

## Files and paths

**L31. One strict 'inside a folder' URL check** (#37, #58, #151 URL part). P3, medium risk, ~10 lines.
Rewrite MaintenanceFileAccess.isItem(_:inside:) (266-270) as a standardized pathComponents comparison, which also fixes a root folder '/' (today it tests against '//'), with a `resolvingSymlinks:` option. PhoneImportCopy.isInside (59-67) and FeedItemPackage.isInside (157-163) call it. Keep M3UPlaylist.isInside (459-466): its callers resolve with realpath(3) first, which the security check relies on (the audits disagreed; the two later verifiers both said keep it). Leave BookContentIndex.isWithin, the DAISY root guards, and the dropFirst prefix uses (AudioEditPackage 81, PhoneImportCopy 176). Run the import, feed and M3U containment tests.

**L32. Library.isPath(_:inTreeAt:) at the string sites** (#151 string part, #131). P3, low risk, ~10 lines.
Delete PhoneFolderSheetModel.isFolder(_:atOrInside:) (530-533), the same body as Library.isPath (Library 1080-1082). Use Library.isPath at SyncCenter 289, LibraryViewModel 921, FileImportService 3685 and Library.applySortToSubfolders (495-498, keeping its root case). The sheets are in L89.

**L37. FileManager and URL folder tests** (#73, #83). P2, low risk, ~60 lines.
Eight private copies of `fileExists(atPath:isDirectory:) && boolValue` (BookExportService 1953-1956, ConflictCopies 245-248, ImportScratchSpace 111-114, FeedIndex 381-384, TranscriptAttachments 107-110, PhoneExportFolder 102-108, DAISYParser+PackageInventory 459-462, StorageDestinationAssessment 277-280) and about 40 inline `ObjCBool` uses (49 in all). Add one nonisolated `URL.isFolder` (follows links) in a new Services/URL+Folder.swift. Delete the seven plain copies; PhoneExportFolder keeps its security scope and calls it. FileImportService.isFolder (1353-1355) and +Packages.isDirectory (567-569) use resourceValues, which does not follow links; leave them, or give them one shared `isFolderNotFollowingLinks`. Leave DataDirectoryMigrator.isFolder (injected FileManager). Convert inline sites only where the result is a plain Bool; the file-folder-missing tri-state sites stay.

## Bugs found

| Draft | Bug | Fix | Priority |
|---|---|---|---|
| L10 (#8) | AudioEditWording.capitalizesTitles and `.capitalized(with: .current)` (AudioEditWording.swift 39, 45-47) read Locale.current, which stays stale after a live interface-language switch, so edit names may be title-cased in Spanish. | Use `InterfaceLanguage.current.language == "en"` and `InterfaceLanguage.current.locale`. Test Spanish ('Cortar 2,5 segundos') and keep AudioEditListTests:595. | P1 |
| L68 (#98) | RecordingEncoder's wait loop (129-141) never checks writer.status. A writer that fails mid-encode (a full disk) leaves isReadyForMoreMediaData false, and the loop polls every millisecond until cancelled. | Check `writer.status == .writing` in the loop and throw, or call AudioEditRenderer.append (1160-1168), which already does. | P2 |
| L70 (#100) | ReadingStatsService.finishedBooks(inYearOf:) (685-691) uses Calendar.current, not the injected userCalendar(), so it can keep a stale time zone (the service's own comment at 110-111) and ignores a test's calendar. | `let calendar = userCalendar()` once. Test at a year boundary. | P2 |
| L88 (#125) | FeedItemBookInfoSheet (164-187, 197-199) shows Title, Format, Author, Feed, Album, Genre, Year, Added as English literals in every language. | InterfaceText.line with existing common.* keys where they exist, new feedItemBookInfo.* keys otherwise, translated into all 24 languages; a test under a non-English interface. | P1 |
| L100 (#143) | Duplicate Finder's ISBN cache (DuplicateFinderView 632-646, 744-785) loads once, so books added or changed while the sheet stays open are matched against stale ISBNs. | Load the uncached EPUBs and drop missing IDs on each scan. | P3 |

Smaller slips fixed by refactors on the way:

- L07: PhoneReaderWording adds '.' after a Chinese or Japanese full stop.
- L08: TimeFormatting.spoken joins with an English ", " in every language.
- L22: MarkdownMarkerWriter.ensureBlankLine misjudges Markdown ending in CR LF.
- L23: the NCC file rule differs between text extraction and version detection.
- L31: MaintenanceFileAccess.isItem mishandles a root folder '/'.
- L89: Move Folder offers destinations that Library then refuses as too deep.

## Rejected findings

| Audit | Finding | Why rejected |
|---|---|---|
| A02 | Thin throwing and non-throwing wrapper pairs on Library folder operations | The normal Swift pattern, 38 call sites; a generic helper would make each call wordier |
| A02 | Title/author filter lowercases every row | Deliberately matches the Library window's search; diacritic or case folding would make the two disagree. Negligible cost |
| A02 | View-name numbering is quadratic | About 10 views, once per config read; a folded-key Set could change which names count as taken |
| A03 | Dead members in the A03 files | Mistaken: all five are used by tests |
| A03 | TitleFolding counts every fold under a lock | Tens of nanoseconds next to a fold; a documented test hook |
| A03 | ISO8601DateFormatter per call in TranscriptCleanupRules | Not a hot path; a static would need nonisolated(unsafe) |
| A03 | Shared decimal-seconds parsing for AudacityLabels and TimeEntry | Two or three shared lines; the rules really differ |
| A05 | PDF page-marker join duplicates the outline join | Not equivalent: the page-marker join keeps pages untrimmed for the PG06 invariant |
| A05 | removeFirst per scalar in the page-break collector | At most 16 scalars; a ring buffer adds code for nothing |
| A06 | 'Only in the cloud' test duplicated for the iPhone copier | Different questions: the copier must also download an older .downloaded version |
| A06 | letter(of:) rebuilds a Locale per book | Linear, milliseconds for thousands of books; a cache adds risk |
| A08 | ISO and day-string formatters rebuilt per call | Four different formats, once per action; one swap would move a date to GMT |
| A08 | UniqueNames.claim restarts at 1 | Tiny inputs; track names are already numbered |
| A08 | KeyPath overload for AppConfig defaults | Saves characters, not places to name a setting |
| A08 | Test-only members in FeedCenter and ConfigService | They read private state; Portability.fileOnly is a schema list tests rely on |
| A09 | Quadratic folder pruning in removeLibraryFolder | Only with kept rows from a newer version, a handful of entries; delicate data-safety code |
| A09 | Test-only wrappers and seams | Mostly mistaken: FeedNetworkRefusal ships for hosted tests; the rest save ~6 lines for ~25 test rewrites |
| A09 | Per-call DateFormatter in OPML export and quarantine | Once per user action |
| A10 | ForTesting hooks compiled into Release | #if DEBUG breaks release-goldens.sh; a test-target move widens access; dead-stripped anyway |
| A10 | Ogg byte-matching helpers allocate per call | A few hundred tiny allocations per header read |
| A10 | Wrapper chain on parseMultiChapterMarkdown | Three documented policies, ~65 call sites, ~5 lines saved |
| A11 | Word-run loop repeated in TranscriptAccuracy | The loops differ in sentence and quotation rules; test-only after L71 |
| A12 | Generic helper for Reset/Rebuild/Move wrapper pairs | After L75 only one pair is left, and it presents differently |
| A12 | iOS stub chooseDestination(from:) | Needed: BookExportSheet in Views/Export builds for both apps and calls it unguarded |
| A13 | Set(skippedHeadingIDs) rebuilt in many places | Only three sites, none in a loop; a cache adds invalidation risk |
| A15 | Transcript and cleanup sheet openers share a closure | A protocol and helper would cost what they save |
| A15 | Case toggle does not revalidate a regex | Not a bug: case-insensitivity never changes whether ICU compiles a pattern |


## Filed issues

Each draft was filed on November 28, 2026, the refactors in the new R family and the bugs in B.

| Draft | Issue | Kind | Priority | Title |
|---|---|---|---|---|
| L01 | R07 | refactor | P1 | Book.hash(into:) hashes ~52 fields; hash the id alone |
| L02 | R08 | refactor | P2 | Book: move the ~52 hand-mirrored stored fields into one Fields struct |
| L03 | R09 | refactor | P1 | Delete dead code: Book skip units, bookByHash, stopMonitoring, deleteBookFile, others |
| L04 | R10 | refactor | P3 | Move the Models' test-only members into the test target |
| L05 | R11 | refactor | P2 | MenuCommands: one PostingCommand view for the Button-posts-notification blocks |
| L06 | R12 | refactor | P2 | MenuCommands: replace 13 hand-written FocusedValueKey structs with @Entry |
| L07 | R13 | refactor | P3 | One SentenceWording.ended for three UI sentence helpers |
| L08 | R14 | refactor | P3 | TimeFormatting: localized list join, one H/M/S clock, one byte-size wording |
| L09 | R15 | refactor | P3 | Add interfaceFormatted(fractionDigits:) for six number formatters |
| L10 | B32 | bug | P1 | AudioEditWording reads the stale Locale.current after a live language switch |
| L11 | R16 | refactor | P3 | Models: compute once (audio base realpath, filter names, braille languages, system sounds) |
| L12 | R17 | refactor | P2 | LibraryComparison: Set lookups, one row dictionary, count(where:) |
| L13 | R18 | refactor | P3 | LibraryViewFilterEvaluator: one feedPredicate for feeds and listsAnyFeed |
| L14 | R19 | refactor | P2 | One CommonWording enum for the shared common.* words (Cancel, OK, Save, Close...) |
| L15 | R20 | refactor | P3 | Fold LenientFields.EntryKey and ShortcutJSONKey into AnyCodingKey |
| L16 | R21 | refactor | P3 | One bounds-checked endian integer reader for the binary parsers |
| L17 | R22 | refactor | P3 | One holds(_:at:) ASCII-signature test for the audio sniffers |
| L18 | R23 | refactor | P2 | Fold MOBIView and KFXView into one checked ByteWindow |
| L19 | R24 | refactor | P3 | One CRC-32 table for ZipCrypto and OwnAudio |
| L20 | R25 | refactor | P2 | One lowercaseHex helper for the eleven digest-to-hex expressions |
| L21 | R26 | refactor | P2 | One whitespaceCollapsed helper for about 20 split/join copies and 6 wrappers |
| L22 | R27 | refactor | P2 | One ensureBlankLine for the converters; drop the normalizeWhitespace forwards |
| L23 | R28 | refactor | P2 | One set of DAISY OPF, NCX and NCC finders with a single NCC rule |
| L24 | R29 | refactor | P3 | Share the ASCII subtag predicates between the two language-tag checks |
| L25 | R30 | refactor | P1 | Kindle readers: stop allocating byte arrays per tag (MOBI hasPrefix, KF8 constants) |
| L26 | R31 | refactor | P2 | Use Ascii for the private byte-class copies in the parsers (add Ascii.hexValue) |
| L27 | R32 | refactor | P3 | One set of XML whitespace and forbidden-character predicates beside XMLEscaping |
| L28 | R33 | refactor | P2 | Route the private XML and HTML escapers through XMLEscaping |
| L29 | R34 | refactor | P3 | Share the 'insert a start heading' tail of the EPUB and MOBI chapter builders |
| L30 | R35 | refactor | P3 | One URL-scheme sniffer for M3U and DAISY |
| L31 | R36 | refactor | P3 | One strict 'inside a folder' URL check by path components |
| L32 | R37 | refactor | P3 | Use Library.isPath(_:inTreeAt:) at the folder-path string sites |
| L33 | R38 | refactor | P3 | Move Parsers' and Services' test-only members (getDuration, braille overloads...) |
| L34 | R39 | refactor | P2 | One generic size-and-weight census for RTF, Word and textutil heading guesses |
| L35 | R40 | refactor | P3 | One ID3v2 header-length helper for the sniffer, FLAC cue reader and OwnAudio |
| L36 | R41 | refactor | P3 | Word and RTF writers: one Windows-1252 table and one page-break span |
| L37 | R42 | refactor | P2 | One URL.isFolder in place of eight private isFolder copies and inline ObjCBool tests |
| L38 | R43 | refactor | P3 | Compile fixed regexes once (textutil CSS, charset, import source pattern) |
| L39 | R44 | refactor | P3 | WavPackHeader.maximumBlockBytes is unused; the header check repeats its literal |
| L40 | R45 | refactor | P2 | Read speed and pitch ranges and the pitch step from SettingsPolicy |
| L41 | R46 | refactor | P3 | iPhone: one PhoneChoiceRow and one choiceSheet helper in Settings |
| L42 | R47 | refactor | P3 | One adjustable-stepper accessibility modifier for iPhone rows and sync controls |
| L43 | R48 | refactor | P3 | iPhone library and reader views: exportSheet, openSheet and one adaptive row layout |
| L44 | R49 | refactor | P2 | iPhone models: drop test-only members; compute the sleep timer value once |
| L45 | R50 | refactor | P3 | PhoneSession: one closeOnScreen helper for bringing the book behind forward |
| L46 | R51 | refactor | P3 | PhoneFocusPolicy.refocus for the sleep, nil, yield, set focus pattern |
| L47 | R52 | refactor | P2 | Fold the three orphan-process sweeps (afconvert, afinfo, textutil) into one rule |
| L48 | R53 | refactor | P2 | VoiceOverFocus: one accessibility-tree search for both focus trigger views |
| L49 | R54 | refactor | P3 | Text and manifest editors: share session plumbing (endAll, checkEveryBook, registry) |
| L50 | R55 | refactor | P2 | Run ffmpeg through WatchedProcess instead of a bare Process with no watchdog |
| L51 | R56 | refactor | P3 | extractFullMetadata: one tag-copy helper and one AVMetadata string loader |
| L52 | R57 | refactor | P3 | AudioEngineService: one interpolation for frame and character offsets |
| L53 | R58 | refactor | P3 | MenuVisibilityManager.startObserving: table-drive the five plain observers |
| L54 | R59 | refactor | P3 | AudioEditError.osStatus and check(_:) for the renderer's OSStatus failures |
| L55 | R60 | refactor | P3 | Small POSIX helpers: POSIXError(errno:), one exclusive rename, FileIdentity inits |
| L56 | R61 | refactor | P3 | FeedCenter: reuse subscribedFeed(at:) and one counted-ID memo |
| L57 | R62 | refactor | P3 | Export's audioFiles(in:) via AudioBookParser.trackPaths |
| L58 | R63 | refactor | P3 | One Int.zeroPadded(toDigits:) for the seven hand-written padders |
| L59 | R64 | refactor | P2 | FileImportService: one staging-prelude helper for the eight imports |
| L60 | R65 | refactor | P2 | FeedStore.updateItem copies and compares the whole feed record on each change |
| L61 | R66 | refactor | P3 | FeedDownloadManager Request.matches and one FeedStore item lookup |
| L62 | R67 | refactor | P2 | Library maintenance: print() failures to DiagnosticLog; drop a duplicate call |
| L63 | R68 | refactor | P3 | FileImportService.md5Hash through FileDigest |
| L64 | R69 | refactor | P2 | Log helpers: Error.logSummary and UUID.logTag for about 57 log strings |
| L65 | R70 | refactor | P3 | NowPlayingService: one global-scope CoreAudio property-address helper |
| L66 | R71 | refactor | P3 | NowPlayingService: one test dispatcher and one targetOwner for remote commands |
| L67 | R72 | refactor | P3 | Decide when to retire ListeningDayKeyMigration (pre-C06 day keys) |
| L68 | B33 | bug | P2 | RecordingEncoder's append loop can spin forever if the writer fails |
| L69 | R73 | refactor | P3 | ReaderRequestStore.shared through a protocol requirement, not three globals |
| L70 | B34 | bug | P2 | finishedBooks(inYearOf:) ignores the injected userCalendar and its fresh time zone |
| L71 | R74 | refactor | P2 | Move TranscriptAccuracy's test-only measurement code out of the app |
| L72 | R75 | refactor | P3 | TextSubstitutionService: one compile-and-cache helper for its two regex caches |
| L73 | R76 | refactor | P3 | StoreBackup.writePointer reuses StoreFetch.write and StoreFetch.modified |
| L74 | R77 | refactor | P3 | OffMainWork: build runThrowing on run and move it to its own file |
| L75 | R78 | refactor | P1 | LibraryViewModel: delete dead methods and the test-only rebuild and word-count ones |
| L76 | R79 | refactor | P3 | Library.adoptFileLocations: one ID index for moved rows' file locations |
| L77 | R80 | refactor | P3 | applyFolderChanges: build the row index and the held folder-path set once |
| L78 | R81 | refactor | P3 | Bookmark mutators: one persistBook helper and updateBook for labels |
| L79 | R82 | refactor | P3 | Progress models: one QuarterTracker; ImportProgress builds its words once |
| L80 | R83 | refactor | P3 | BookExportModel: resolve the selected conversion once per kind |
| L81 | R84 | refactor | P2 | Reader navigation: chapter-hop helpers and two drivers for sentence and paragraph moves |
| L82 | R85 | refactor | P2 | One normalizedPlace for skipByTime and skipCharacters' chapter crossing |
| L83 | R86 | refactor | P1 | timeEstimateForHeading should reuse estimatedCharsInHeading |
| L84 | R87 | refactor | P2 | One audioSeekTime helper; delete relativeCharacterOffset |
| L85 | R88 | refactor | P3 | Feed succession: one itemsBeyond helper for both callers |
| L86 | R89 | refactor | P3 | Reader display refresh: one clearDisplayedPlace for the two early exits |
| L87 | R90 | refactor | P3 | SettingsViewModel: one broadcast(_:) and a table of plain Bool preferences |
| L88 | B35 | bug | P1 | Feed-item Book Info labels are hard-coded English |
| L89 | R91 | refactor | P2 | Folder destination sheets: shared options, subtree-depth rule, one sheet view |
| L90 | R92 | refactor | P2 | Listening controls: ContinuationPicker, SpokenCheckbox and NextBookWindowRule reuse |
| L91 | R93 | refactor | P3 | Feed wording: no DateFormatter built for each item date |
| L92 | R94 | refactor | P3 | Feed folder search: case-insensitive range, no lowercasing per item |
| L93 | R95 | refactor | P2 | One WindowCommandRouting.accepts and an onWindowCommand modifier for window commands |
| L94 | R96 | refactor | P1 | ReaderViewModel: one onTargetedCommand helper for its 22 guarded command sinks |
| L95 | R97 | refactor | P2 | One NSSavePanel.present(on:completion:) for sheet-or-free-standing panels |
| L96 | R98 | refactor | P2 | View style modifiers: secondaryCaption, SettingHint and sectionHeading |
| L97 | R99 | refactor | P3 | Split MetadataEditorView into shared chrome plus EPUB and audio editors |
| L98 | R100 | refactor | P2 | Settings: $model.prop bindings instead of hand-written Binding(get:set:) |
| L99 | R101 | refactor | P3 | UnlabeledStepper for the empty-label stepper recipe |
| L100 | B36 | bug | P3 | Duplicate Finder's ISBN cache goes stale while the sheet stays open |
| L101 | R102 | refactor | P3 | One XMLParser.untrusted factory so the entity rule lives in one place |
| L102 | R103 | refactor | P3 | JSON coders: one StoredJSON factory and shared encoder/decoder in SyncValueCoding |
| L103 | R104 | refactor | P3 | Locks: withLock everywhere, OSAllocatedUnfairLock<State> for the value boxes |
