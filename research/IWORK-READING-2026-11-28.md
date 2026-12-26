# Reading Keynote, Numbers, and Pages files: research
<!-- research for the brief of November 28, 2026 (agent iwork, branch formats/iwork); it corrects the "keep refusing" verdicts of FORMATS-RESEARCH-2026-10-17.md 2.10 and 6.1 and of SLIDES-AND-SHEETS-2026-11-24.md -->

Part of [the research folder](README.md).
Marks: **verified** means read in a primary source this session; **observed** means seen in a real file with a scratch script; **unchecked** means not confirmed.

## Summary

- The earlier verdict, "undocumented and changing between releases, so refuse", is too strong for text.
  The parts a text reader needs kept the same field numbers from the 2013 files to those of format version 26.0.0 (observed on 12 real files, and verified by comparing the schema dumps of Keynote 10.2 and 14.5).
- A text reader needs no schema compiler and no library: a raw Snappy decoder (about 80 lines), a protobuf wire-format reader (about 120 lines), and the numbers of about 60 fields.
- What changes between releases is elsewhere: styles, charts, formulas, animation, collaboration.
  A reader that follows only the references below and ignores every field it does not know is not broken by those.
- Built on this: Pages body text with headings and tables, Keynote slide by slide with titles and notes, Numbers a sheet and a table at a time.
- Files of iWork '09 are XML and are not read here; a Pages '09 file carries `QuickLook/Preview.pdf`, which the PDF reader reads.
  Files of 2013 and later carry only JPEG previews (observed), so the PDF fallback serves old Pages files only.
- Not built: asking the installed app to export by AppleScript.
  None of the three apps is on this Mac, so it could not be run even once (see the last section).

## Sources and their licences

- [obriensp/iWorkFileFormat](https://github.com/obriensp/iWorkFileFormat), MIT (verified in its README): the container, the framing, `ArchiveInfo`, and a 2013 dump of every message, Pages' `TP` messages among them.
- [psobot/keynote-parser](https://github.com/psobot/keynote-parser), MIT (verified in its README and `pyproject.toml`): schema dumps of Keynote 10.2 to 14.5 with each version's type registry, and real `.key` test files.
- [masaccio/numbers-parser](https://github.com/masaccio/numbers-parser), MIT (verified in `LICENSE.rst`): `docs/api/file-format.rst`, the fullest description of tables and cell records, and about 150 real `.numbers` files.
- [Apache Tika](https://github.com/apache/tika)'s Apple test documents, Apache 2.0: real Pages, Keynote, and Numbers files of 2009, 2013, and 2018.
- [isoparametric/python-pages](https://github.com/isoparametric/python-pages), MIT (verified in its `LICENSE`): a report on Pages' text and styles, and a current Pages template.
- The 6over3/WorkKit package is AGPL-3.0 and was not read.
- No code was copied from any of them.
  The message and field numbers are facts about Apple's files; the reader is written from them and checked on the real files.
- The real files were read in a scratch folder and are not in the repository; the repository's own samples are made by `Scripts/make-iwork-samples.py`.

## The container

- A document of 2013 or later is a ZIP archive (verified, observed):
  - `Index/*.iwa`, the objects;
  - `Data/`, pictures and media;
  - `Metadata/Properties.plist`, with `fileFormatVersion` ("2.0.24" in a 2013 file, "26.0.0" in a 2025 one);
  - `preview.jpg`, `preview-web.jpg`, and `preview-micro.jpg`.
- A package form is a folder holding `Index.zip` with the same `Index/*.iwa` inside (verified).
  A package zipped by hand or by a mail program is a ZIP whose entries sit under `Name.key/`, with `Name.key/Index.zip` inside (observed in Tika's `testKeynote2018.key`).
- An iWork '09 file is a ZIP of `index.xml` (Pages, Numbers) or `index.apxl` (Keynote), with `QuickLook/Thumbnail.jpg`; Pages adds `QuickLook/Preview.pdf` (observed in five files, and in the repository's `Pages_4.pages`).
- A password-protected file of 2013 or later holds `.iwpv2` (a verifier) and often `.iwph` (the hint), and its `.iwa` entries are AES-128 encrypted (verified in numbers-parser's notes).
  It is refused as a password-protected document.

## IWA: Snappy chunks around protobuf

- An `.iwa` file is a run of chunks (verified, observed).
  Each has a 4-byte header: a zero byte, then the chunk's compressed length as 24 bits, little-endian.
  The chunk is one raw Snappy block: no stream identifier and no checksum, unlike Snappy's framing format.
- A raw Snappy block is a varint of the uncompressed length, then elements whose low two tag bits say literal, or copy with a 1-, 2-, or 4-byte offset.
  The format is public ([format_description.txt](https://github.com/google/snappy/blob/main/format_description.txt), BSD).
  Writers keep each chunk to 65,536 uncompressed bytes.
- No small permissive Swift implementation was worth taking: a decoder is about 80 lines, and the app's own lets every length be bounded.
- The uncompressed bytes are archives back to back (verified, observed):
  - a varint, the length of an `ArchiveInfo` message;
  - `ArchiveInfo`: `identifier` = 1 (the object's number in the document), `message_infos` = 2, `should_merge` = 3;
  - `MessageInfo`: `type` = 1, `version` = 2, `length` = 3, then reference lists;
  - the payloads, one after another, each as long as its `MessageInfo` says.
- An object's type number says which message its payload is.
  The numbers come from each app's registry: the same number can mean another message in another app (type 1 is Keynote's document and Numbers' document; Pages' is 10000; observed).
- A reference to another object is `TSP.Reference`, whose field 1 is the identifier (verified).

## Text: the storage

Every text of the three apps is a `TSWP.StorageArchive`, type 2001 (2005 is the same message; verified in both registries).

- `kind` = 1: body 0, header 1, footnote 2, text box 3 (the default), note 4, cell 5.
- `text` = 3: the characters, as one or more strings to join.
- `table_para_style` = 5: entries of a character index (in UTF-16 units) and a reference to a paragraph style, one entry for each paragraph.
  An entry without a reference carries on the style before it (observed: the three bullets of a real slide's body have one styled entry and two bare ones).
- `table_attachment` = 9: where each U+FFFC of the text stands and the object it stands for:
  - `TSWP.DrawableAttachmentArchive` (2003), whose field 1 leads to a table, a text box, or a picture;
  - `TSWP.FootnoteReferenceAttachmentArchive` (2008), whose field 2 is the footnote's own storage;
  - a page or slide number (2043, and the like), which is not read.
- `table_deletion` = 22: the ranges a tracked change deleted (unchecked on a real file; read from the schema).
- Characters (observed): a line feed ends a paragraph, U+0005 is a page break (in `Pages_5.pages`), U+2028 a line break, and U+0004 a section break (unchecked).
- A paragraph style is `TSWP.ParagraphStyleArchive` (2022): `super` = 1 is `TSS.StyleArchive` with `name` = 1, `style_identifier` = 2, and `parent` = 3; `para_properties` = 12 holds `outline_level` = 27.
- **Headings** never come from the style's name, which is in the document's language and the author's to change.
  - A current document's styles carry the identifier of the built-in style each began as: "text-0-paragraphstyle-Title", "text-11-paragraphstyle-Heading 1", "text-20-paragraphstyle-Body 1" (observed in a 2025 template and a 2019 Keynote file, whose style names are Indonesian).
    The reader takes the built-in name at the identifier's end: Title is level 1, Subtitle level 2, Heading N level N, as in the Word and OpenDocument readers.
  - A 2013 document's identifiers are numbers ("paragraph-style-35"), and its outline levels are in order: "Heading 1" and "Title" 0, "Heading 2" 1, on to "Heading 9" 8, and "Body" 4294967295 (observed).
    The reader takes the outline level only for a style with no built-in identifier.
  - The outline level alone is not enough: in the 2025 template "Heading 3" has level 0 and "Heading 4" level 1 (observed).
  - A style with neither (a variation the author made) takes its parent's.
- Keynote uses the same styles and levels for its bullets, so only a Pages body has headings.

## Pages

- The document object (identifier 1, type 10000) is `TP.DocumentArchive`: `body_storage` = 4 (verified in the 2013 dump, observed in a 2013 file and the repository's `Pages_5.pages`).
- A page-layout document has no body storage, or an empty one; its text is in the text boxes of `floating_drawables` = 3, whose `page_groups` = 1 hold `drawables` = 4, each with `drawable` = 1 (verified in the dump; unchecked on a real page-layout file).
- Headers and footers are storages of kind 1, read only for a listener who asks for them (next section).
- Pages keeps no page numbers: pages are laid out when the document opens, so only a page break in the text marks a page, and the reader writes no pages.

### Headers, footers, and comments (added December 25, 2026)

Sources: the 2013 dump of obriensp/iWorkFileFormat, and the report and tests of isoparametric/python-pages (both MIT).
Observed in `Pages_5.pages`, Tika's `testPages2013.pages`, and python-pages' `default.pages` (2025): the same objects and numbers in all three, but every header in them is empty.

- The body storage's `table_section` = 17 names a `TP.SectionArchive` (type 10011) at the index where each section begins.
- `TP.SectionArchive`: `inherit_previous_header_footer` = 17 (set in the only section of all three files), first page different = 18, even and odd pages different = 19, the first page hides them = 28, and the page masters of the first page = 23, the even pages = 24, and the odd pages = 25.
- With 18 and 19 off, the odd pages' master is every page's: python-pages writes its header there, and Pages shows it (from its report, unchecked here).
- `TP.PageMasterArchive` (type 10143): `headers` = 1 and `footers` = 2, three storages each, for the left, the middle, and the right.
- `TSWP.NumberAttachmentArchive` (type 2043), a page number in a text: `super` = 1 with `string_equivalent` = 1 and `kind` = 2 (page number 0, page count 1, footnote mark 2), and `string_value` = 3.
- A comment (python-pages, from a file Pages made): a text's `table_highlight` = 23, and in current files field 25, whose entries hold a range (1: start 1, length 2) and a reference (2), names a `TSWP.HighlightArchive` (type 2013), whose field 1 names a `TSD.CommentStorageArchive` (type 3056).
- `TSD.CommentStorageArchive`: the text = 1, the date = 2, the author = 3, and the answers = 4, each another such object; `TSK.AnnotationAuthorArchive` (type 212) has the name = 1.
- No real file with words in a header, or with a comment, was read here: both are tested on objects built in code.

## Keynote

- Document (identifier 1, type 1) → `show` = 2 → `KN.ShowArchive` (type 2) → `slideTree` = 3 → `slides` = 2: the slide nodes in order (verified, observed in five files).
  The old `rootSlideNode` = 1 with `children` = 1 is read when `slides` is empty (unchecked on a real file).
- `KN.SlideNodeArchive` (type 4): `slide` = 2, and field 4, named `isHidden` in 10.2 and `isSkipped` in 14.5 (verified): the slide is skipped in the show.
- `KN.SlideArchive` (type 5; 6 is a master, never in the tree): `titlePlaceholder` = 5, `bodyPlaceholder` = 6, `owned_drawables` = 7, `note` = 27.
- **What is on the slide is `owned_drawables`.**
  A slide always names a title and a body placeholder, but one the author removed is not among the owned drawables and holds no text (observed in two files).
- `KN.PlaceholderArchive` (type 7): `super` = 1 is a `TSWP.ShapeInfoArchive`, and `kind` = 2 says slide number 1, title 2, body 3, object 4.
- `TSWP.ShapeInfoArchive` (2011), a text box: `owned_storage` = 4 (`deprecated_storage` = 2 in old files).
- `TSD.GroupArchive` (3008): `children` = 2.
  A picture or a movie (3005, 3007) begins with `TSD.DrawableArchive`, whose `accessibility_description` = 8 is its alt text (verified; unchecked on a real file).
- `KN.NoteArchive` (type 15): `containedStorage` = 1 (observed: "A nice note").
- Order: the title first, then the owned drawables in their order, which is back to front as in PowerPoint; the slide-number placeholder is left out.
  The position repair of the slides design is not built.

## Numbers, and every table

- Document (identifier 1, type 1) → `sheets` = 1 → `TN.SheetArchive` (type 2): `name` = 1, `drawable_infos` = 2, `is_hidden` = 25 (verified).
- A table anywhere (a sheet, a slide, a Pages body) is `TST.TableInfoArchive` (6000) → `tableModel` = 2 → `TST.TableModelArchive` (6001): `base_data_store` = 4, `number_of_rows` = 6, `number_of_columns` = 7, `table_name` = 8, `table_name_enabled` = 22.
- `TST.DataStore`: `tiles` = 3, `stringTable` = 4, `rich_text_table` = 17, `format_table` = 22, and the row and column headers (1 and 2), whose buckets (6006) give each row's or column's `hidingState` = 3.
- `TST.TileStorage`: `tiles` = 1 (each `tileid` = 1 and a reference = 2) and `tile_size` = 2, 256 rows unless stated.
- `TST.Tile` (6002): `rowInfos` = 5; each `TileRowInfo` has `tile_row_index` = 1, the older buffer and offsets (3, 4), the newer (6, 7), and `has_wide_offsets` = 8.
- Offsets are 16-bit, one for each column; 0xFFFF means no cell, and a wide offset counts in units of four bytes.
- **The newer cell record** (version 5, in the newer files; verified, observed): 12 bytes of header (version, type, then a 32-bit mask at byte 8), then the fields the mask names, in order:
  a 16-byte decimal (0x1), a double (0x2), seconds since 2001 (0x4), a string key (0x8), a rich-text key (0x10), then 4-byte keys of styles and formats.
  Types: 2 number, 3 text, 5 date, 6 true or false, 7 duration, 8 error, 9 rich text, 10 currency.
- **The older record** (versions 1 to 4; SheetJS's notes, Apache 2.0, from memory, then observed on a 2013 file whose words, numbers, and dates all read right): flags at byte 4, and after the keys the flags name, a string key (0x10), a double (0x20), and a date (0x40).
- Strings are a `TST.TableDataList` (6005): `entries` = 3, each `key` = 1 and `string` = 3; a rich text entry's `rich_text_payload` = 9 leads to a payload (6218) whose `storage` = 1 is a storage.
- A formula's cell holds its last result, so no formula is evaluated.
- A cell's format (`TSK.FormatStructArchive` in the format list): `format_type` = 1 (258 is percent, 257 currency), `decimal_places` = 2, `currency_code` = 3, `date_time_format` = 14.
- The old record's formats are not read: its numbers are written plainly and its dates as a long date.

## Stable or not, measured

- Field for field, the messages above are the same in the dumps of Keynote 10.2 (2020) and 14.5 (2025): `StorageArchive`, the attribute tables, `ParagraphStyleArchive`, `ShapeInfoArchive`, `ShowArchive`, `SlideTreeArchive`, `NoteArchive`, `PlaceholderArchive`, `Tile`, `TileRowInfo`, `TileStorage`, `HeaderStorage`, `DrawableArchive`, `GroupArchive` (verified with a script over both dumps).
- Where a message changed, fields were added or renamed and none the reader uses was renumbered: `SlideNodeArchive` 4 is `isHidden` then `isSkipped`; `SlideArchive` 17 is `master` then `template_slide`.
- The type numbers the reader uses are the same in both registries (verified for 26 of them).
- Twelve real files from 2013 to format version 26.0.0 read with one code path, but for the cell record, which has two (observed).
- What would break the reader: Apple renumbering a field (not seen in twelve years of files), or a new cell record version, which the reader meets by leaving the cell empty.

## What the reader was checked against

Real documents, their object files unpacked by a script and read in a scratch folder by the reader's own five core files compiled as a command-line probe (observed; none is in the repository, and the ZIP opener was not part of the probe):

- Pages: Tika's `testPages2013.pages` (body, a table in the text, a floating text box), the repository's `Pages_5.pages`, and python-pages' blank template (no text: nothing read).
- Keynote: Tika's `testKeynote2013.key` (three slides, a note, a table) and `testKeynote2018.key` (a zipped package), and keynote-parser's `simple-oneslide.key` and `table.key`.
- Numbers: Tika's `testNumbers2013.numbers` (old cell records: words, numbers, and dates), and numbers-parser's `format-1`, `issue-102-v15.1` (format version 26.0.0), `test-formats` (rich text cells), `test-empty-rows`, `test-7` (a package's `Index.zip`: percent and pound formats), `pre-bnc`, and `issue-50`.
- `issue-50.numbers` has one table of 65,553 rows in 257 tiles and a string list in segments: every row read in order, in 95 ms.
- `format-1.numbers` reads as the CSV beside it in numbers-parser's tests, row for row.
- Not found as real files, so read only from made ones: a Pages document with heading styles in use, footnotes, tracked changes, hidden rows and columns, a skipped slide, a slide tree of the old form, and cell records of versions 1 to 3.

The repository's samples are made by `Scripts/make-iwork-samples.py`, and the tests' other documents by `IWorkFixture`, both written from this page.

## Size and safety

- New code only: no library, so the apps grow by the reader itself.
- Every length comes from the file: each is checked before a byte is read, a chunk's output is capped, the whole of a document's objects is capped, and rows, columns, slides, and nesting have limits.
- A reference loop (a group in itself, a style whose parent is itself) is cut by a depth limit.
- A file that gives no text is refused with the advice the format had before.

## Asking the app to export (not built)

- Each app's AppleScript dictionary has `export` with `as PDF`, `Microsoft Word`, `Microsoft PowerPoint`, `Microsoft Excel`, or `CSV` (unchecked: read from memory of Apple's dictionaries, with no app here to open one).
- The Mac's `Info.plist` already has `NSAppleEventsUsageDescription`, whose sentence speaks of speech and would need to cover this too; macOS asks the person once for each app.
- It would launch the app, which shows its window and can put up its own dialogs (a missing font, a newer file version).
- None of the three apps is installed on this Mac, and the rules forbid launching one unattended, so no line of it could be tested.
  The recommendation is to build it in a session where the user can answer the system's prompt, behind a plain alert that names the app.
