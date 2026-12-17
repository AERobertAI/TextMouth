# B28: an EPUB with DRM is told as copy-protected, not as damaged (GPT-6.3 Astra)

Slug: `astra-b28`. Issue: B28 (`issuelib show B28`), assigned to you.
Branch: make `fix/b28-epub-drm-astra` from **70462b1f4** (`git switch -c fix/b28-epub-drm-astra 70462b1f4`).

TextMouth tells a copy-protected Kindle book and a copy-protected audio file apart from a damaged one, but it never reads an EPUB's `META-INF/encryption.xml`. An EPUB whose content documents are encrypted (Adobe ADEPT, Readium LCP, Apple FairPlay) is therefore refused as if it were damaged, or read with chapters missing. Breaking or removing DRM stays out of scope.

## Items (one commit each, with its test)

1. **Read `encryption.xml`.** When it names at least one content document (a chapter, the navigation, a picture the text needs), refuse the book as copy-protected, before any chapter is parsed. Font obfuscation alone (the IDPF and Adobe font algorithms, `http://www.idpf.org/2008/embedding` and `http://ns.adobe.com/pdf/enc#RC`) is not DRM: such a book imports as today. Also treat a `META-INF/rights.xml` (ADEPT) or a `META-INF/license.lcpl` (LCP) beside encrypted entries as protected. Read the XML through the app's existing untrusted-XML path (entities refused), within the archive limits every reader already uses.
2. **The words.** Use the same refusal as a copy-protected Kindle book (`MOBIError.copyProtected`'s path, `TextMouth/Parsers/MOBIBook.swift` and how the import shows it): find its wording and reuse it rather than writing a new sentence. If an EPUB needs words of its own, they are `InterfaceText.line` calls translated into all 24 languages.
3. **Every way an EPUB comes in.** Import, Add from URL, a ZIP holding an EPUB, and re-reading a book in the library (Redo Text Extraction) all reach the check, on the Mac and the iPhone (shared code).
4. **Tests:** EPUBs made in the test (never a real protected book): one with an encrypted chapter (refused as copy-protected, with the words), one with only obfuscated fonts (imports, text intact), one with an `encryption.xml` that names a missing file, and a hostile `encryption.xml` (huge, deeply nested, an entity). Put them in the iPhone's unit bundle too, if the EPUB tests' files already are.

## Neighbours

No other agent works in the EPUB parser tonight. `b65` upgrades ZIPFoundation: if your train fails in ZIP listing, say so rather than chasing it.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B28`; `research/PASSWORD-PROTECTED-BOOKS-2026-11-24.md` (what passwordresearch found about EPUB DRM); `doclib find "copy-protected"`.

## Stop

Merge main with `--no-ff`; `make typecheck-tests REF=<tip>`, `make typecheck-ios`, `make typecheck-ios-tests` if you touched a shared test file, `make lint-tests`, the tools tests; one train with `--areas import,readers,library --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines.
