# Pictures in every format: one reference, one path, nothing kept on disk (design, November 30, 2026)

Issue FR70, branch `research/pictures-design`, agent `picturesdesign`.
A design only: no Swift was changed, nothing was built.
Every statement about today's code was read in the code at main 5f4abd43a; what was not read is marked unchecked.
It builds on `research/IMAGE-DESCRIPTIONS-2026-11-24.md` (FR42), whose phase 3, "Sources", this page replaces.

## 1. Summary

- The shared reference exists already: a Markdown image, `![words](<locator>)`, which `HTMLToMarkdownConverter` writes for EPUB, HTML, and the formats read through it.
  A description joins it as its words plus the inert marker `<!-- picture: machine|edited <digest16> <check8> -->` (`MarkdownPictureMarker`).
  The design keeps that form unchanged and makes every other reader write it.
- What is missing is one writer (so no reader has its own copy of the rules) and one source protocol (so Describe Pictures can ask any book for a picture's bytes by its locator).
- Describe Pictures never extracts an EPUB's pictures to disk today: it loads one picture's bytes at a time and lets them go (`EPUBPictures.picture(at:)`).
  The design keeps that for every format.
  A scratch folder is used only where reaching one picture means decoding everything before it, and it lives outside the library.
- Nothing new goes into a book's package, so sync sees only descriptions.json change, as it does since B37.

*(First commit: sections 3 to 5 follow the survey of each format's reader, which is being written.)*
