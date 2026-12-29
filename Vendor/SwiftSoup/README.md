# SwiftSoup, vendored

This folder holds SwiftSoup 2.13.9 (commit `18b80329749eca5ea29fc50211dca5c7eff5bfec`
of https://github.com/scinfu/SwiftSoup), the HTML and XML parser every
TextMouth reader of markup uses, under its own MIT licence (`LICENSE`, copied
unchanged). TextMouth compiled it as a Swift package until November 14, 2026,
when it became this folder, a static library target of `project.yml`
(`SwiftSoup` for the Mac app, `SwiftSoup_iOS` for the iPhone app).

Do not edit the files in `Sources/`: `Scripts/vendor/swiftsoup/make_vendor.py`
writes them, and writes them again on every upgrade.

## What the script changes

Attributes, and the statement fixes listed under them. No statement, expression,
or declaration of the tokeniser, the tree builders, the entity table, or the
serialiser is touched, and no file is left out.

- Every `@inline(__always)` is removed: they told the compiler to copy a helper
  into every caller, which made a whole-module build three times the size.
- Every `public` and `open` is removed, except on the declarations whose names
  are in `Scripts/vendor/swiftsoup/allow-api.txt` (what TextMouth and its tests
  call). Compiled as one module, the compiler then drops what nothing reachable
  uses, such as the cleaner. `Scripts/vendor/swiftsoup/internal.txt` lists the
  few lines that share an allowed name but must stay internal.
- `@inlinable` and `@usableFromInline` are removed (they matter only across modules).
- Every class that no class inherits from is marked `final`.

`Scripts/vendor/swiftsoup/test_make_vendor.py` proves it: with those attribute
words taken out of both the release and this copy, the fixes' lines put back
as the release has them, and white space ignored, every file is equal. No
package checkout is left on a Mac that builds from this copy, so the test
takes a clone of the release's tag: `TEXTMOUTH_SWIFTSOUP_CHECKOUT=<checkout>`.

## TextMouth's statement fixes

`FIXES` in the script holds each one as the release's lines and their
replacement, with its measurements; a fix whose lines a release no longer
holds exactly once stops the script. Every fixed line in `Sources/` carries
a `TextMouth (FU23)` or `TextMouth (FU129)` comment. They change what SwiftSoup costs, never what it
answers (`research/READER-MODE-SPEED-2026-11-30.md`).

- **The index of elements by an attribute's value** (`Element.swift`, twice).
  The first `[name=value]` selector on a document builds it. It took the
  inner dictionary out, added to the copy, and stored it back, which copied
  the whole inner dictionary on every addition: the square of the page's
  different `href` values. It is added to in place.
- **The cache of selector results each element is given** (`Element.swift`,
  three places). An element a selector is run on from a string got a results
  cache and a record of its last 512 queries, with all their room taken at
  once: 54 KB an element. The room now grows as it is used.
- **An element's attributes** (`Attributes.swift`, twice). An element with
  one attribute took room for sixteen in two lists, about 1.5 KB, which most
  of a page's tree was: 2,040 bytes for each link of a page of links, 714
  now. Both lists grow as attributes come.
- **Attributes read for the first time** (`Attributes.swift`, three places).
  Asking a paragraph for an attribute it lacks collects all it has, and each
  one collected told every element above it that its indexes were old. The
  list is now put together first and told of once: 3.6 ms in place of 12 for
  512 paragraphs with a class and a style.

## Why

The package was compiled file by file at `-Osize` (smallest) to avoid the
forced inlining, which made parsing slower. A whole-module build of this copy at
`-Osize` is smaller and faster than the package was (the November 14, 2026
research, `research/HTML-PARSER-AND-IMPORT-RESEARCH-2026-11-14.md`, section 1.4). The
trees are the same: `SwiftSoupCorpusTests` (hosted, with every train) and
`Scripts/test/swiftsoup-corpus/run.py` (a Release build over the full corpus)
compare every document of `TestData`, and damaged copies of each, parsed three
ways, against what the released package built.

## How to upgrade

1. Get the new release's checkout (for example, resolve it as a package in a
   scratch project, or clone the tag into a scratch folder).
2. Run `python3 -I Scripts/vendor/swiftsoup/make_vendor.py --source <checkout>`.
   Update `RELEASE_VERSION` and `RELEASE_REVISION` in the script and the
   numbers in this file. If it stops because `internal.txt` names a line the
   release no longer has, update that entry. If a build then says a name is
   inaccessible, add the name to `allow-api.txt`; if it says a public declaration
   uses an internal type, add its line to `internal.txt`.
3. Run `python3 -I Scripts/vendor/swiftsoup/test_make_vendor.py`.
4. Run `Scripts/test/swiftsoup-corpus/run.py` through the heavy-work lock, with
   `--upstream <checkout>`: the new release against the new copy. A release is
   allowed to build different trees than the last one; if it does, the corpus
   test's manifest (`TestData/soup-corpus/manifest.tsv`) must be recorded
   again from the new release's own package (see `SwiftSoupCorpusTests`), and
   the difference reviewed: `MarkupNesting` mirrors the tree builder's rules
   and may need the same change.
5. Run `SwiftSoupCorpusTests`, the golden tests, and the `import`, `readers`,
   `feeds`, and `web` areas.
6. Check each statement fix against the release: if it fixed the same thing
   itself, take the fix out of `FIXES`.
