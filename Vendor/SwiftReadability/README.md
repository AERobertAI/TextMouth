# SwiftReadability, vendored

This folder holds SwiftReadability (commit `dc2f411e5aefeadd56c19f5a7664f5c9ae509a96` of https://github.com/lake-of-fire/swift-readability), a Swift port of Mozilla's Readability (Firefox's Reader View), under its own BSD 3-Clause licence (`LICENSE`, copied unchanged).
Mozilla's Readability is under the Apache License 2.0, and its notice travels with the port (`NOTICE-Mozilla-Readability`, copied unchanged from the checkout's `tmp-readability/LICENSE.md`).
TextMouth's reader mode for web pages and HTML books uses it (FR67).

Do not edit the files in `Sources/SwiftReadability/`: `Scripts/vendor/swiftreadability/make_vendor.py` writes them, and `--check` says whether they are still what it writes.
`Sources/TextMouthDoor/ReaderArticle.swift` is TextMouth's own file, and the script leaves it alone.

## How it is built

It is compiled inside the vendored SwiftSoup module: `project.yml`'s `SwiftSoupLibrary` lists `Vendor/SwiftSoup/Sources` and this folder's `Sources`.
SwiftReadability uses names SwiftSoup keeps internal (`UTF8Arrays`, `utf8Array`, `tagNameUTF8`, `getElementsByTag`, and about a dozen more), and the vendored SwiftSoup keeps most of its own API internal so the compiler can drop what the app never reaches.
Inside the module every one of those names is in reach, so no line of SwiftSoup changes and nothing more of it is made public.

## What the script changes

- `import SwiftSoup` lines are removed, since the files are part of that module.
- Every `public` is removed. The module's one door to the extractor is `ReaderArticle.extract(from:)`.
- `@_spi(Bench)` lines are removed, since the attribute is refused on a declaration that is not public.

## What is left out

- `ReadabilityJavaScriptResource.swift` and `Resources/`: Mozilla's JavaScript, which TextMouth never runs.
- The benchmark target.
- The tests and their fixtures, which are real sites' pages and stay out of this repository.

## How to upgrade

1. Clone the new revision into a scratch folder.
2. Set `REVISION` in the script and the commit in this file, then run `python3 -I Scripts/vendor/swiftreadability/make_vendor.py --source <checkout>`.
3. If the build says a SwiftSoup name is missing, the port has moved to a newer SwiftSoup than the vendored one: upgrade SwiftSoup first (`Vendor/SwiftSoup/README.md`).
4. Run `HTMLReaderModeTests`, and measure both apps' sizes on a train with `--ios-size`.
