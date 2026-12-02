# SwiftReadability, vendored

This folder holds SwiftReadability (commit `dc2f411e5aefeadd56c19f5a7664f5c9ae509a96` of https://github.com/lake-of-fire/swift-readability), a Swift port of Mozilla's Readability (Firefox's Reader View), under its own BSD 3-Clause licence (`LICENSE`, copied unchanged).
Mozilla's Readability is under the Apache License 2.0, and its notice travels with the port (`NOTICE-Mozilla-Readability`, copied unchanged from the checkout's `tmp-readability/LICENSE.md`).
TextMouth's reader mode for web pages and HTML books uses it (FR67).

`Scripts/vendor/swiftreadability/make_vendor.py` writes the files in `Sources/SwiftReadability/`, and `--check` says whether they are still what it writes.
To change one, edit it, then run the script with `--write-patch`, which records the change in `Scripts/vendor/swiftreadability/textmouth.patch` (TextMouth's edits, below).
The files in `Sources/TextMouthDoor/` are TextMouth's own, and the script leaves them alone: `ReaderArticle.swift` is the module's door to the finder, and `ReaderSpeed.swift` holds what the edits call.

## How it is built

It is compiled inside the vendored SwiftSoup module: `project.yml`'s `SwiftSoupLibrary` lists `Vendor/SwiftSoup/Sources` and this folder's `Sources`.
SwiftReadability uses names SwiftSoup keeps internal (`UTF8Arrays`, `utf8Array`, `tagNameUTF8`, `getElementsByTag`, and about a dozen more), and the vendored SwiftSoup keeps most of its own API internal so the compiler can drop what the app never reaches.
Inside the module every one of those names is in reach, so no line of SwiftSoup changes and nothing more of it is made public.

## What the script changes

- `import SwiftSoup` lines are removed, since the files are part of that module.
- Every `public` is removed. The module's one door to the extractor is `ReaderArticle.extract(from:)`.
- `@_spi(Bench)` lines are removed, since the attribute is refused on a declaration that is not public.
- TextMouth's edits are applied: `textmouth.patch`, a unified diff against the copy the three edits above make.
  A hunk that does not fit exactly where it says stops the script, so an upgrade cannot apply an edit to moved code.

## TextMouth's edits

Each edited place carries a `TextMouth (FU23)` comment.
All but the first change what the finder costs, never the article it finds: `ReaderModeGoldenTests` holds every page of `TestData/reader-mode` to its recorded article, and `ReaderModeWorkTests` holds the costs.
`research/READER-MODE-SPEED-2026-11-30.md` has the measurements.

- **Dictionaries keyed by the element** (`ArticleGrabber.swift`).
  The finder's scores, text lengths, link densities, and table verdicts were keyed by `ObjectIdentifier`, an address a new element can be given once the first is removed, so one page could give different articles from run to run.
  `ElementKey` holds its element, and the two dictionaries never emptied between attempts drop the replaced nodes' entries.
- **The byline check** (`ArticleGrabber.swift`).
  `isCompactStandaloneBylineParagraph` read its paragraph's parent whole for every paragraph.
  A parent's text is read once for the pass, and not at all for a paragraph that cannot be a byline; `isKnownAuthorLabel` asks for the labels before it reads its node.
- **The walk** (`ArticleGrabber.swift`, `Postprocessor.swift`).
  Both copies of `getNextNode` call `Element.nextInDocumentOrder`, which steps on from the element's own place where SwiftSoup's `nextElementSibling()` lists the parent's children on every call; `hasFollowingArticleBody` steps the same way.
- **Loose text into paragraphs** (`ArticleGrabber.swift`).
  `putPhrasingContentIntoParagraphs` gathers a div's runs from its last child back and takes each run's nodes out last node first.
  The nodes changed are the same ones, which matters: SwiftSoup writes an unchanged node out from the page's own bytes.
- **White space and temporary text** (`ArticleGrabber.swift`, `RegExUtil.swift`).
  `accumulateNormalizedLength` answers ASCII and everything past U+3000 without Unicode's tables.
  `RegExUtil.normalize` joins runs of white space in Swift (`joinedWhiteSpaceRuns`), as its pattern `\s{2,}` did through `NSRegularExpression`, without copying each text to UTF-16 and back; `RegExUtil`'s other helper runs in an autorelease pool of its own.
- **One text collector** (`ArticleGrabber.swift`).
  Its private copy of `textContentPreservingWhitespace`, the same as `Helpers.swift`'s for every element it was given, is gone.
- **Work counts** (`ProcessorBase.swift`, `Readability.swift`, and the places above).
  `ReaderWork` counts the text read, the sibling nodes passed, and the child nodes shifted, for the tests.

## What is left out

- `ReadabilityJavaScriptResource.swift` and `Resources/`: Mozilla's JavaScript, which TextMouth never runs.
- The benchmark target.
- The tests and their fixtures, which are real sites' pages and stay out of this repository.

## How to upgrade

1. Clone the new revision into a scratch folder.
2. Set `REVISION` in the script and the commit in this file, then run `python3 -I Scripts/vendor/swiftreadability/make_vendor.py --source <checkout>`.
   If it says the patch does not fit, the release changed code an edit touches: see whether the release fixed the same thing, apply what is still needed by hand, and write the patch again (`--write-patch`).
3. If the build says a SwiftSoup name is missing, the port has moved to a newer SwiftSoup than the vendored one: upgrade SwiftSoup first (`Vendor/SwiftSoup/README.md`).
4. Run the `web` area (`HTMLReaderModeTests`, `ReaderModeGoldenTests`, `ReaderModeWorkTests`), and measure both apps' sizes on a train with `--ios-size`.
   A release is allowed to find different articles: review each difference `ReaderModeGoldenTests` reports, then record them again (`TestData/reader-mode/README.md`).
