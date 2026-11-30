# Pictures in every format: one reference, one path, nothing kept on disk (design, November 30, 2026)

Issue FR70, branch `research/pictures-design`, agent `picturesdesign`.
A design only: no Swift was changed, nothing was built or measured.
Today's behaviour was read in the code at main 5f4abd43a, by this agent and three read-only surveyors; a claim a surveyor inferred and nobody read is marked "inferred".
Every size, time, and line count is an estimate.
It builds on `research/IMAGE-DESCRIPTIONS-2026-11-24.md` (FR42) and replaces that page's phase 3, "Sources".

## 1. Summary

- **The shared reference exists already.**
  It is a Markdown image, `![words](<locator>)`, which `HTMLToMarkdownConverter` writes for EPUB and HTML books.
  A description joins it as its words, followed by the inert marker `<!-- picture: machine|edited <digest16> <check8> -->` (`MarkdownPictureMarker`).
  The design keeps that form byte for byte and makes every other reader write it.
- **Two things are missing.**
  One writer, so no reader has its own copy of the rules; and one source protocol, so Describe Pictures can ask any book for a picture by its locator.
- **Pictures are not extracted to disk, and should not be.**
  Describe Pictures loads one EPUB picture into memory at a time and lets it go (`EPUBPictures.picture(at:)`).
  Every format can do the same, so the user's "only while captioning" becomes "only the picture in hand, only in memory".
- **Nothing new goes into a book's package.**
  Sync uploads every file it finds in a package, so an extracted picture there would travel as a change to the book.
- **Outside EPUB, almost every reader loses the picture.**
  Five formats drop it without a trace, four read its description as an ordinary paragraph, and PDF and comics keep only the words Vision reads in it.

## 2. What each reader does today

"Place" is whether content.md holds anything at the picture's place.
"Bytes" is whether code exists that can reach the picture's bytes.
Only EPUB can be described (`LibraryViewModel.canDescribePictures(of:)`).

| Format | Place | Author's words | Caption | Bytes |
|---|---|---|---|---|
| EPUB | `![alt](<src>)` | `alt` only | `figcaption` as its own paragraph | yes (`EPUBPictures`) |
| HTML file, feed article | `![alt](<src>)` | `alt` only | as EPUB | no: only the one file is in the package |
| Web archive | `![alt](<src>)`; a `data:` source kept whole | `alt` only | as EPUB | in the file's subresources, never read |
| Markdown | the author's own image, as written | its alt | none | no: sibling files are not copied |
| DAISY 2.02 | `![alt](<src>)`; inline fragments alt only | `alt` | none | yes (`DAISYFileProvider.readFile`), source path dropped |
| DAISY 3 | `![alt](src)`, unescaped and without angle brackets | `alt`; `prodnote` skipped whole | runs on after the picture (inferred) | yes, same |
| Kindle KF8 | `![alt](<kindle:embed:…>)` | `alt` | as EPUB | record reader exists, no mapping |
| Kindle MOBI 6 | `![alt](<>)`: `recindex` is lost (inferred) | `alt` | none | same |
| Kindle KFX | nothing unless it has alt, then `![alt](<>)` | `$584` alt | tables only | `KFXContainer.rawBytes`, unused |
| DOCX | nothing | none: `descr` and `title` never read | ordinary paragraph (inferred) | ZIP helpers; relationship ID in hand |
| Word 2003 XML | nothing | none | ordinary paragraph (inferred) | none: `w:binData` skipped, no base64 reader |
| Word 97-2003 | nothing: characters 0x01 and 0x08 dropped | none | ordinary paragraph (inferred) | Data stream open; no picture offset read |
| RTF, RTFD | nothing: `\pict`, `\object`, attachments skipped | none | ordinary paragraph (inferred) | none: hex and `\bin` thrown away |
| ODT | a paragraph, only when described | `svg:desc`, else `svg:title`, as plain text | ordinary paragraph (inferred) | `Package.part`; `xlink:href` not read |
| PowerPoint, ODP, .ppt | a paragraph, only when described | `descr`, `svg:desc`, `wzDescription`, as plain text | none | ZIP helpers; .ppt's Pictures stream unopened |
| Sheets (XLSX, ODS, XLS) | nothing | none | none | ZIP helpers; drawings never opened |
| Pages, Numbers, Keynote | a paragraph "Picture: …", only when described | accessibility description | none | `Data/` folder never listed |
| PDF | the words Vision reads in an image region, as bare lines | none: `/Alt` never read | none | region re-rendered (`PDFRegionRendering`) |
| Picture, comic (CBZ, CBR, CB7, CBT) | a page marker; the page's recognized words | none | none | `PageImageBook.decodedPage(at:)` |

Three smaller facts shape the design.

- `HTMLToMarkdownConverter` has no case for `svg`, `figure`, `picture`, `object`, or `math`, and reads no `aria-label`, `title`, `role="img"`, or `alttext` on a picture; an `<svg><image>` cover writes nothing.
- A picture inside a heading is written as its alt text only, with no image.
- A RAR, 7z, or tar comic is unpacked whole into a stored ZIP in the temporary folder (`ArchiveStandIn`), kept for 60 seconds; a protected archive's copy is held in memory.

## 3. The shared reference

### 3.1 Its form

    ![alt text or nothing](<locator>)<!-- picture: machine 3fa9c1d2e4b60718 5e1f9a2b -->

- **The words** are the author's description: the format's alt text, else its title where the format has both.
  A picture with none has empty words, which reads as nothing, as an EPUB's does today.
- **The locator** is the format's own name for the picture, and only that format's source reads it.
  Nothing reads a locator aloud, and no export writes one (`ExportDocumentWalker` writes an image as its alt text).
- **The marker** is unchanged: present only once a description from descriptions.json stands in the words.
- **The identifier that lasts** is the digest in the marker and in descriptions.json, the SHA-256 of the picture's bytes.
  The locator finds the bytes; the digest says they are still the same picture after a re-read or on another device.

| Kind of book | Locator | Example |
|---|---|---|
| EPUB, HTML, DAISY, KF8 | the book's own source, as today | `../images/fig1.png` |
| ZIP containers: DOCX, ODT, slides, sheets, iWork, CBZ | the entry's path | `word/media/image3.png` |
| Web archive | the subresource's URL, or the `data:` URL itself | `https://…/a.png` |
| Kindle MOBI 6, KFX | the record index, the resource name | `#record-17` |
| RTF, Word 97-2003, .ppt, Word 2003 XML | the picture's number in the file | `#picture-5` |
| PDF | the page and the rectangle on it, in points | `#page-12-72,340,300,220` |
| Picture file | the page of the file | `#page-1` |

EPUB and DAISY resolve a locator against the chapter's own document, as `EPUBPictures.path(ofPictureAt:inDocument:)` does; every other locator is whole.

### 3.2 Nothing heard twice

- **A caption stays where it is, as text.**
  It is never copied into the words.
- **Words equal to the caption beside them are written once.**
  A reader that knows a picture's caption hands it to the writer; when the two match after whitespace and case are folded, the reference keeps the words and the caption paragraph is left out.
- **Words that are only the picture's file name count as none** (`IMG_0042.jpg`): question 6.
- **The description paragraphs of today become the reference's words.**
  ODT, slides, and iWork write the same words in the same place, so the reading text does not change; iWork's "Picture:" opening is question 8.
- **A description never repeats text the book already reads.**
  A PDF region and a page picture have their recognized words in the text already, so their source says so and the template leaves "Text in the image" out.

### 3.3 How speech reads it, and braille shows it

Nothing changes in what is said.
An author's words are read as they are, the computer's after "Image, described by the computer:", and a picture with no words says nothing (`PictureWording`, `MarkdownParser.readImage`).
A braille display and a braille export show the reading text, so they show the same words.
"Pictures read" then works on every format, since `PictureLineFilter` works on the `PictureLine`s the parse notes (question 47 of November 28).

Two wishes of the user's need the reference and are designed for here, built in their own issues.

- **Saying a book has undescribed pictures (FR62).**
  The parse notes an empty reference too, as a `PictureLine` of no length; that is `ReadingTextCache` layout 4, one re-parse of each book and no re-read.
  The count of undescribed pictures is then known without opening the book's file, for Book Information and for dimming Describe Pictures… when there is nothing to do.
- **A note where any description starts (FR64).**
  Speech preparation can speak a cue at each `PictureLine` without adding a word to the text, so no place moves and the setting can silence it.

In Edit Text a book with many pictures gains one line for each; the user steps past them as past page markers.

### 3.4 How a description joins it

As today: `PictureMarkdown.weaving` writes the description as the words of a reference that has none, then the marker, when the book's text is written.
The weaver asks the source for the digest of each empty reference's picture and looks it up in descriptions.json.
An author's words are never replaced, and an edit in Edit Text makes the description the user's (`readSource(ofText:)`).

### 3.5 Which formats read again

| Formats | Cost |
|---|---|
| EPUB, HTML | none: they write the form already, and the converter calls the writer with the same result |
| DOCX, ODT, RTF, RTFD, Word 97-2003, Word 2003 XML, slides, Keynote | one version raise each in `PageReaderVersions`, when its phase ships; each reads again only its own books |
| DAISY, MOBI, KFX | one raise each: DAISY 3's image form changes, and MOBI 6 and KFX gain their locators |
| Sheets, Pages, Numbers, web archive, Markdown | no version exists to raise; they gain references at the next Redo Text Extraction |
| PDF, picture, comic | no raise recommended: no recognition cache exists, so a raise runs Vision again over every scanned book (question 2) |

A re-read changes the reading text only where a reader newly reads an author's description (DOCX, RTF, Word, sheets); saved places follow their words through `PlaceRelocator`, as in a Redo Text Extraction.
Describe Pictures needs no re-read first: it lists pictures from a fresh reading of the book's file, never from content.md, and writes the text afterwards.
Phase 1 must prove by a test that an empty reference in a paragraph of its own adds nothing to the reading text; that was not checked.

## 4. The shared path

Three small types, in `TextMouth/Parsers/` and `TextMouth/Services/Pictures/`.

- **`PictureReference`** (words, locator, optional caption) is the one writer.
  `markdown` gives the form of section 3.1, with `MarkdownLiteral.escaped` and the destination escaping that is private to the converter today.
  `html` gives an `<img>`, for the readers that go through `RTFHTMLWriter`.
  The rules of section 3.2 live here and nowhere else.
- **The block models gain a picture.**
  `RTFInline.picture(PictureReference)` serves RTF, Word, Word 2003 XML, ODT, and slides at once, since all reach the converter through `RTFHTMLWriter`.
  `OfficeRun.descriptionSize`, the sentinel that marks a description paragraph today, goes away, as do `SlideBlock.picture(description:)`'s paragraph and iWork's.
  DOCX, sheets, PDF, page pictures, and DAISY 3 write Markdown themselves and call `markdown` directly.
- **`PictureSource`** is the one way to a picture, opened for a book and closed after use:

      protocol PictureSource {
          /// The picture a locator names: its file's bytes, or a rendering of it.
          func picture(at locator: String, inDocument base: String?) -> PictureContent?
          /// Whether the book's text already reads the words in its pictures.
          var readsPictureTextItself: Bool { get }
      }

  `PictureContent` is `.file(Data)`, digested as its bytes, or `.rendered(CGImage, placeDigest:)` for a PDF region.
  `PictureSources.open(for: Book)` returns the format's source, or nil for a format with none.
- **`BookPictures`** holds what `EPUBPictures` holds for EPUB alone today: listing the undescribed places, loading one, and weaving a record into Markdown.
  `EPUBPictures` shrinks to a source of about 60 lines.
  `canDescribePictures(of:)` becomes "the format has a source", and `MarkdownCacheService.pictureDescriptions(of:)` loses its EPUB guard.

A PDF region has no file of its own, and its rendering differs between a Mac and an iPhone.
Its digest is therefore of its place: the SHA-256 of the book file's digest and the locator.
Replacing the PDF's file drops its descriptions; every other format keeps them while the picture's bytes are the same.

## 5. Extracted only while describing

**Recommendation: never to disk.**
The reference gives what extraction was wanted for, a way to reach each picture in any format, at no cost in space.

- **Where pictures go:** into memory, one at a time, as today (`PictureDescriber.describing(_:beside:loadingEach:progress:)`).
- **How long they stay:** for the seconds one picture takes to describe.
- **How they are let go:** the bytes go out of scope before the next picture is asked for; nothing is deleted, so nothing can be left behind by a crash.
- **How a picture is found again:** `source.picture(at: locator)`, then its digest is compared with the place's, as `EPUBPictures.picture(at:)` does, so a file changed since the listing is passed over.
- **What a source may hold while it is open:** the open archive, and an index of where each picture starts (RTF's `\pict` groups, a .doc's Data stream, a .ppt's Pictures stream), built in one pass.
- **The one file on disk** is the stand-in that a RAR, 7z, or tar comic already makes in the temporary folder.
  The source holds it for the run and removes it at the end; the 60-second keep would otherwise unpack the archive again and again during a long run.
  A stand-in left by a crash stays in the system's temporary folder until the system empties it; that is so at import today.
- **A protected book's pictures** are never written anywhere; its stand-in stays in memory, as it does today.

If a scratch folder is ever needed, it goes under `MachineLocalPaths.caches`, is named for the process as `ArchiveExtractionDirectory`'s folders are, and is swept at launch; never the package, never the data directory.

## 6. Sync

Descriptions travel with the book as descriptions.json, and stay the only thing a run changes that travels (B37).

- **No picture file is ever written into a package.**
  `StoreBackup.listedFiles` takes every file of a package but five named exceptions, and `travels(_:)` counts every one but bookInfo.json and the derived text as the book.
  An extracted picture there would upload, make a new version of the book, and, with a visible name, could be taken for the book's own file on another device (inferred from `StoreUpdate`).
- **None is written into the data directory either.**
  On the Mac it may be inside iCloud Drive or another cloud drive, which uploads whatever appears.
- **Writing references changes no traveling file.**
  content.md and contentIndex.json are derived text, so a re-read for references uploads nothing, and each device reads its own.
- **A locator never travels.**
  descriptions.json finds pictures by digest, so a Mac and an iPhone agree whatever each one's reader wrote.
- **A run does not hold sync off, and need not.**
  The record is written once, atomically, at the run's end.
- **One existing leak to close:** descriptions.json.before-describing travels too (inferred from `travels(_:)`), so each run uploads the old record with the new.
  It should join `isLeftOut` (question 9).

## 7. Size and time

For a book of 1,000 pictures of half a megabyte each.

| What | Cost |
|---|---|
| References in content.md | 30 to 70 bytes each: about 50 kB |
| Descriptions and markers in content.md | about 51 bytes of marker and 100 to 300 of words each: about 0.3 MB |
| descriptions.json | 0.5 to 3 MB, more when many pictures hold tables; the evidence is stored with each |
| Extra disk during a run | none; for a RAR, 7z, or tar comic the archive's unpacked size, as at import |
| Memory during a run | one picture: at most 16 megapixels decoded on the Mac, 4 on the iPhone (`PageImageDecoding`) |
| Listing, before a run | every undescribed picture read once for its digest: 0.5 GB, seconds on a Mac, perhaps tens of seconds on an iPhone |
| Describing | seconds a picture, so one run of 1,000 (`maximumPicturesPerRun`) is tens of minutes to over an hour |
| Each later rebuild of the book's text | the digest pass again, to weave the record |
| A PDF region | one rendering each, at 2 to 4 pixels a point; unmeasured |

- **On the iPhone** the limits already in place carry over: one picture in memory, 4 megapixels, 1,000 a run, Cancel after the picture in hand.
  The one new risk is a large protected RAR or 7z comic, whose stand-in is in memory; the source should refuse such a run past a size limit rather than fill memory.
- **Extracting everything instead** would cost the pictures' size again on disk, 0.5 GB here, for no gain.
- **The digest pass can be saved** by recording each picture's locator and the book file's digest in descriptions.json and weaving by locator while the file is unchanged; an added optional field, about 80 lines, worth doing only if the pass is measured as slow.

## 8. Phases

Each ships alone; lines of Swift are without tests, which are about as many again.

1. **The shared path, EPUB moved onto it (about 400 lines).**
   `PictureReference`, `PictureSource`, `BookPictures`; the converter calls the writer; empty references noted in the parse (layout 4).
   No book reads differently; the EPUB tests of FR42 are the proof.
2. **ZIP office formats (about 700).**
   DOCX (`a:blip r:embed`, `wp:docPr descr`), ODT, PowerPoint and ODP, Pages, Numbers, and Keynote; the block models' picture case.
   Describe Pictures works on all of them.
3. **PDF and pictures of pages (about 600).**
   A reference at each image region, keeping which region each recognized line came from; a tagged PDF's `/Alt` as the author's words, after a spike; a reference on each page picture that holds no words.
4. **The HTML family completed (about 800).**
   DAISY 3's image form, `prodnote`, and `imggroup` captions; DAISY 2.02's base path; KF8, MOBI 6, and KFX locators and their bytes; web archive subresources and `data:` sources; `svg` images, `role="img"`, `aria-label`, and the caption rule in the converter.
   The caption rule and the new HTML cases change what some EPUB and HTML books read, so both read again once.
5. **Old binary formats (about 1,100).**
   RTF `\pict` and RTFD attachments, Word 97-2003's Data stream, .ppt's Pictures stream, Word 2003 XML's `w:binData`, and the drawings of XLSX, ODS, and XLS.
   The most code for the fewest books.
6. **Pictures that are not in the package (about 300, and questions 3 and 4).**
   An HTML or Markdown book's sibling pictures copied at import.

FR62 and FR64 can follow phase 1; question 50 of November 28 (describing an edited book) is separate and untouched here.

## 9. Questions for the user

1. **Extract pictures to disk while describing, or keep each in memory only?**
   Recommended: memory only; the result is the same, and nothing can be left behind, uploaded, or fill an iPhone.
2. **Read again every book of a format when its reader gains references, so "Pictures read" and the undescribed count work without Describe Pictures?**
   Recommended: yes for the office and Kindle formats, which take seconds a book; no for PDF, pictures, and comics, which would run text recognition again and gain theirs when described or next read again.
3. **Copy the pictures that sit beside an HTML or Markdown file into its package at import, from now on?**
   Recommended: yes, up to a size limit; books already imported cannot gain them.
4. **Fetch a feed article's pictures from the web to describe them?**
   Recommended: not now; their alt text is read already, and fetching tells the site what is being read.
5. **For comics and scanned pages, describe only a page on which no words were found?**
   Recommended: yes; a page with words is read already.
6. **Treat alt text that is only a file name as no description?**
   Recommended: yes; Word's "Description automatically generated" text stays the author's for now.
7. **When a picture's alt text and its caption are the same words, say them once?**
   Recommended: yes.
8. **Keep "Picture:" before an iWork picture's description?**
   Recommended: until FR64's cue exists, then drop it so every format reads alike.
9. **Keep the previous descriptions file on its own device instead of uploading it at each run?**
   Recommended: yes.
10. **Where should a spreadsheet's pictures be read?**
    Recommended: after the rows of their sheet, in phase 5.
11. **Is the order of the phases right: Word, slides, and iWork, then PDF, then the rest?**
    Recommended: yes, unless PDF matters more to you, in which case phases 2 and 3 swap.
