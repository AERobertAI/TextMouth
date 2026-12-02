# Reader mode's pages and the articles found in them

Each `NAME.page` is a web page, and `NAME.article` is what reader mode's article finder (the vendored SwiftReadability) finds in it.
`ReaderModeGoldenTests` finds every page's article again and compares it with its file, byte for byte, so a change to the finder that changes any article fails.

Every page is made up; none is a site's markup or text.
The files end in `.page`, not `.html`, so that `SwiftSoupCorpusTests`, which gathers every `.html` under `TestData`, leaves them alone.

- `layout-LAYOUT.page`: one layout of `Scripts/test/reader-speed/main.swift`, at a small size (`reader-speed page LAYOUT COUNT`).
- The rest are written by hand, each for paths the layouts do not reach:
  metadata and bylines (`news-furniture`), old markup and line breaks (`blog-brs`), table layouts (`table-layout`),
  an article so short the finder tries again with fewer rules (`short-retry`), the Japanese rules (`japanese`),
  lists, forms and embedded frames (`recipe-lists`), code, a definition list and an inline picture (`manual-code`),
  a page that is all comments (`forum-comments`), a page with no article (`links-only`), and thirty wrappers around the text (`deep-wrappers`).

An article file holds four lines (`title:`, `byline:`, `readerable:`, `length:`, with `-` for none), then the article's HTML and a line end.
A page with no article is recorded as `NO ARTICLE`.

## Recording them again

The articles were recorded on November 30, 2026 from the finder as it was before FU23 changed it.
`forum-comments` is the exception: that finder gave several different articles for it from one run to the next, and its file is the one answer the finder gives since `ElementKey`.

Record again only when a change is meant to alter an article (an upgrade of SwiftReadability, or a fix of a port bug), and review every difference:

    python3 -I Scripts/test/reader-speed/run.py record

It builds the probe from `Vendor/` and writes each `NAME.article` beside its page.
