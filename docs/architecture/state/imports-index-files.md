# Imports: a book's index file
<!-- id: imports-index-files; keys: index file, Open Book, container.xml, package document, FR79, F2; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
Imports: a book kept unpacked in a folder is in [Imports: folders](imports-folders.md#a-book-kept-unpacked-in-a-folder).

## What choosing an index file does
<!-- id: index-file-action; keys: PublicationIndexFile, importChosenFile, indexFileAction, Open Book, Import Folder, FR79, F2, org.idpf.epub-folder; src: TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Services/FileImportService+IndexFiles.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouthProductionTests/PublicationIndexFileImportTests.swift; status: incomplete; issues: FU48 -->

A book's index file (FR79, F2) is a file that stands for the book kept unpacked in its folder (`PublicationFolder`).
`FileImportService.importChosenFile(from:toFolder:observer:)` replaces `importFileWithReport` in `LibraryViewModel.importSingleFileAsync` and asks `indexFileAction(for:onPhone:)` first.
`onPhone` is set only in an `#if os(iOS)` branch, since `IOSBranchTests` requires the iPhone's types to be named only there.

- The action is one of four:
  - `importAsFile` sends the file to `importFileWithReport` unless it is a [lone iPhone correction](imports.md#files-chosen-together-on-the-iphone).
  - `importFolder(folder)`: on the Mac, `importFileWithReport(from: folder)`, the path Import Folder… takes, so the folder's checksum is the same and `isFromFolder` keeps the original from being offered for deletion;
  - `refuseWithoutBook`: an `IndexFileWithoutBookError`, worded by `IndexFileWording`, thrown inside an `ImportRun` so the failure names the file;
  - `refuseChooseTheFolder`: on the iPhone, `PhoneImportRefusal.indexFile`, worded by `PhoneImportWording.indexFileRefusal` with the name of the Add to Library choice.
- On the iPhone, `indexFileAction` returns `refuseChooseTheFolder` for a [BARD package file](imports-braille.md#bard-braille-books) by extension, and for a DAISY book's `ncc.html` by name.
  For other candidates it asks `PublicationIndexFile.role(ofFileAt:)`, which reads only the chosen file.
  A DAISY 3 package document and an ordinary web page named `index.html` pass through as files.
- `FileImportService.supportedTypes` offers, on the Mac only, `com.apple.ibooks.epub` (the type macOS 27.2 gives a folder named `.epub`, measured) and `org.idpf.epub-folder`, so Open Book… can choose one.
  The folder then takes the `importAsFile` path, which imports a folder.
- Open Book… and a file opened from Finder both reach `importSingleFileAsync` through `importBooks(in:)`.
  `LibraryViewModel.importPlan(for:)` pairs each source with whether it is asked (`asksIfIndexFile`), and only an item chosen by itself is: `sources == [url]`.
  A package file found inside a folder that the folder check turned down is imported as the file it is, by `importFileWithReport`, never asked, so nobody is sent to a folder's import by Import Folder… (B60).
  `importSingleFileAsync(from:...asksIfIndexFile:)` takes the flag, true by default.
  Left (FU48, the checker's reading, not run): Import Folder… on a folder of loose package files imports nothing on either app.
  Each top-level .opf is tried as a DAISY book and refused ("Missing DAISY content: No DTBook XML found in DAISY package"), one failure per file, and no HTML file is imported.
- The tests are `PublicationIndexFileTests` (the roles, the folder each leads to, and the refusals) and `PublicationIndexFileImportTests` (the imports, the panel, and the iPhone's refusal, which runs in the `phone` area too).

## Telling an index file, and its folder
<!-- id: index-file-roles; keys: PublicationIndexFile.role, resolve, MarkerFacts, packageDepthLimit, Refusal, eBraille 8.2, section 8.2, link rel; src: TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouthProductionTests/PublicationIndexFileTests.swift -->

`PublicationIndexFile` knows a file by its name (`hasIndexFileName`, cheap, asked of every file chosen) and then by what it holds (`role(ofFileAt:)`), never by its name alone.

- The roles:
  - `epubContainer`: `container.xml`, whose root is `container` in the OPF container namespace;
  - `packageDocument`: an `.opf` of EPUB's namespace, or one whose `dc:format` names eBraille (`MarkerFacts.isEBraille`); a DAISY 3 one is none, and keeps its route;
  - `contentTypes`: `[Content_Types].xml`, root element Types, of a Word, PowerPoint, or Excel folder;
  - `openDocumentManifest`: `META-INF/manifest.xml`, root element manifest;
  - `eBrailleNavigation`: `index.html`.
- `MarkerFacts` reads a marker's first 64 KB (`XMLDocumentSniffer.scanLength`) for its root's name and namespace, and for the paths it lists (`listedPaths`: a package document's `item` elements, an Office package's `Override` parts, an OpenDocument manifest's entries).
- eBraille 1.0 requires its entry page to be `index.html` (section 4.2) with a `link` whose `rel` is `publication`, whose `href` is the package document, and whose `type` is `application/oebps-package+xml` (section 8.2).
  `linksAnEBraillePackage` reads the file's start with SwiftSoup (`MarkupGuard.parse`) for such a link, taking `rel` as a list of words, and a `.opf` `href` for a link with no `type`.
  The `type` decides, since a W3C Publication Manifest page uses the same `rel` for a JSON manifest.
  Inside a folder `detect` calls eBraille, `index.html` counts by its name and place, whatever it holds.
- `resolve(_:)` gives the Mac a `Resolution`, `.folder(url, book)` or `.refused(Refusal)`.
  A container and an OpenDocument manifest stand for the folder above their `META-INF`, and `[Content_Types].xml` and the entry page for their own.
  A package document is looked up through the container of each folder up to `packageDepthLimit` (3) above its own, nearest first; one that no container names stands for its own folder.
- `Refusal` is `noBook` (the folder is no book of the file's kind), `listedFilesMissing` (a container whose package document is not there, or a lone package document none of whose listed files is), or `holdsOtherFiles(folder:example:)`.
  Each wording ends by telling the person to choose a folder with Import Folder… (`IndexFileWording`).

## The folder holds only the book
<!-- id: index-file-holds-book-alone; keys: bookAlone, holdsOtherFiles, Downloads, __MACOSX, iTunesMetadata, harmlessTopNames, listingReadLimit; src: TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Models/IndexFileWording.swift, TextMouthProductionTests/PublicationIndexFileTests.swift -->

Importing a folder packs every file in it, so choosing one file of a book unzipped into Downloads would pack Downloads.
`bookAlone` refuses that from the folder's top-level names, before any byte of the book is read or packed.

- Every visible name at the folder's top must be the book's own:
  - its format's fixed names (`mimetype` and `META-INF`; `[Content_Types].xml` and `_rels`; eBraille's `package.opf` and `index.html`);
  - the file chosen, the folders its container names, and the first part of each path the listing file lists;
  - or one of `harmlessTopNames`: `__MACOSX`, `iTunesMetadata.plist`, `iTunesMetadata-original.plist`, and `iTunesArtwork`.
  Case is ignored, as the Mac's disks ignore it.
- Any other name refuses the file, naming the folder and the first other name by `localizedStandardCompare`.
- The harmless names are the checker's reading of Books' folders, not a measure.
- The listing file is read up to `listingReadLimit` (4 MiB), against 64 KB for a marker, since a package document lists every file of its book.
  4 MiB, tens of thousands of files, is a reading and not a measure.
- Import Folder… does not apply the rule, so a book among other files imports through it, all of them packed.
  Names inside a listed folder are not checked.
- A symbolic link at the top counts as another file, and `FolderContents` skips links.
