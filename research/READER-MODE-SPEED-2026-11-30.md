# Reader mode's article finder: why it was slow on long pages, and what was done (FU23)

November 30, 2026. Branch `perf/reader-mode-speed`.

The user asked why reader mode's article finder (the vendored SwiftReadability, FR67) is so slow, where it can be made faster for longer files, and whether its limit of 150,000 characters can rise.

## The answer in short

- Seven things made it slow or heavy. Four grew with the square of the page, two held memory that was no longer needed, and one was a slow lookup made for every character.
  None is in Mozilla's algorithm: each comes from the port, or from what a SwiftSoup call costs.
- All seven are fixed. Time and memory now grow as the page does, on every layout measured.
- A news page of 400,000 characters took 3.7 seconds and 256 MB, and now takes 0.16 seconds and 21 MB.
  2 million characters of it take 0.8 seconds and 64 MB.
- No article changed: 130 real pages, 72 made-up layout pages, and the 28 pages kept in the repository give the articles the unchanged finder gave.
- One bug of the port was found on the way: the same page could give different articles from one run to the next. It is fixed.
- The limit is raised from 150,000 to 2,000,000 characters, with three guards for pages laid out in costly ways.
  The measurements over a million characters run on GitHub with the branch's train, and whoever reads them may lower it.

## How it was measured

- **The probe.** `Scripts/test/reader-speed/main.swift`, compiled with `Vendor/SwiftSoup/Sources` and `Vendor/SwiftReadability/Sources` as one module at `-Osize`, whole-module, as `project.yml` builds them for Release (`run.py` beside it).
  A debug build was never timed.
- **The machine.** An 8 GB Apple silicon Mac, Swift 6.4.2 (Xcode 27.2), with other work running beside it.
- **The pages.** Made-up pages in eighteen layouts (`reader-speed layouts`), each at sizes that double, so a step's growth shows: twice the page for twice the time is linear, for four times the time quadratic.
- **Each page in a process of its own**, timed by the uptime clock around the parse and the extraction, its peak memory from `/usr/bin/time -l`.
- **Where the time went.** The port's own step timings (`Readability.parseWithTimings`), and `sample` on the running probe for the functions under each step.
- **Sizes.** The unchanged finder was never run past 600,000 characters, and no run passed 2 minutes or 1 GB.
  The finder, with some or all of the fixes in, was run locally on a few larger pages while the fixes were made (up to 8 million characters and 6 seconds); they are marked "local" below.
  The full set at 1, 2 and 4 million characters is `run.py big`, which `ReaderModeBigPageTests` runs on GitHub only.
- **Sameness.** Before the first fix, the unchanged finder's output was recorded on three sets of pages, and compared after every fix:
  1. the 130 test pages of Mozilla's Readability (Apache 2.0, commit `ab4027a`), real sites' pages, kept in a scratch folder and never committed;
  2. 72 made-up pages, the eighteen layouts at four sizes;
  3. the 28 made-up pages of `TestData/reader-mode`, which `ReaderModeGoldenTests` now checks on every train.

## The article that changed from run to run

The first recording could not be repeated: 2 of Mozilla's 130 pages gave a different article on a second run of the unchanged finder.
A made-up page of forum comments (`TestData/reader-mode/forum-comments.page`) gave four to six different articles in forty runs of one process.

The finder keeps each element's score, text length, link density, and table verdict in dictionaries keyed by `ObjectIdentifier`, which is the element's address.
Its search removes elements and makes new ones (`<p>` for loose text, `<div>` for the article).
A new element can be given the address of a removed one, and it then reads the removed one's entry as its own.
Which address it gets depends on the allocator, so the article did too.
Two of the dictionaries were also never emptied between the finder's attempts, though the comment beside the other two says why they must be.

`ElementKey` is the element by identity, held while its entry lives, so its address is never given out again.
With it, three runs of all 130 pages agree; 128 pages give the unchanged finder's article, and the other two give one of the articles it gave.
This is the one change that alters output, and the old output was a bug of the port (Mozilla's keeps such values on the node itself).

## The seven causes

Times are of the probe, on the page named; "local" marks a fixed-finder page over a million characters.

1. **The byline check read each paragraph's parent whole.**
   `isCompactStandaloneBylineParagraph` (the port's own, not Mozilla's) reads the whole text of the paragraph's parent, through a regular expression, for every paragraph of the article.
   800 paragraphs side by side, 361,000 characters: 4.2 seconds, 4.0 of them here, and 626 MB.
   Fix: a parent's text is read once for the pass; a paragraph that is empty or over 100 characters, or a page with no author label, is answered without it.
   After: 0.2 seconds, 20 MB.
2. **The walk asked SwiftSoup for each next sibling.**
   `getNextNode` (two copies) calls `Element.nextElementSibling()`, which lists every element child of the parent and searches the list, on each call. In a browser the same property costs nothing.
   3,200 paragraphs, 1.4 million characters (local): 2.0 seconds, 1.6 of them in three walks.
   Fix: `Element.nextInDocumentOrder`, one walk for both, steps on from the element's own place.
   After: 0.4 seconds.
3. **A div's loose text was taken out first node first.**
   `putPhrasingContentIntoParagraphs` removes each text or inline node of a div to put it in a new paragraph, and SwiftSoup moves every later child along for each removal.
   A div of 12,800 lines with a `<br>` after each: 0.79 seconds, 0.34 here; a div of 12,800 lines with two inline elements in each: 1.9 seconds.
   Fix: the runs are found from the last child back, and each run's nodes leave last node first.
   After: 0.50 and 0.73 seconds, and twice the div is twice the time.
4. **SwiftSoup copied its index by attribute value for every attribute.**
   The first `[name=value]` selector on a document builds an index of elements by the values of eighteen attributes, `href` among them.
   It takes the inner dictionary out of the outer one, adds to the copy, and stores it back, which copies the whole inner dictionary each time.
   The finder's `script[type=application/ld+json]` selector paid it: 12,800 links to different addresses (local, measured before the fix on this one page), 1.42 seconds; 6,400, 0.41.
   `HTMLParser` pays it for every HTML book (`meta[name=author]`).
   Fix: the entry is added to in place. After: 0.25 seconds, and 0.12.
5. **SwiftSoup gave every queried element 54 KB of empty cache.**
   An element a selector is run on from a string gets a cache of results and a record of its last 512 queries, both taking all their room at once.
   The finder asks every candidate for its links: a table of 3,200 rows held 173 MB of them (local, 1.5 million characters).
   Fix: the room grows as it is used. After: 33 MB for the whole extraction.
6. **Temporary text waited for the end of the extraction.**
   Foundation's regular expressions leave a match and a bridged copy of their text for the thread's autorelease pool.
   The finder reads the same text many times, so the copies added up to hundreds of megabytes; this, with cause 1, is the likely source of the 8 GB the builder saw.
   Fix: `RegExUtil`'s two helpers run in a pool of their own. Four towers of nested divs: 324 MB to 60 MB.
7. **White space was looked up in Unicode's tables one character at a time.**
   `normalizedTextLength` asked `Unicode.Scalar.Properties.isWhitespace` for every character of every candidate.
   It grows only as the page does, but it was 36% of a large news page's time.
   Fix: ASCII, and everything past U+3000, is answered without the tables. The top-candidate step: 822 to 162 milliseconds on 4 million characters (local).

## Before and after, layout by layout

The largest of three sizes, and what twice the page cost against the size below.
Both columns are the same pages; every article is the same in both.
`nested` here is towers 200 divs deep, and `deepcjk` 100.

| Layout | Characters | Elements | Before | After | Before, memory | After, memory | Twice the page costs, before | after |
|---|---|---|---|---|---|---|---|---|
| flat | 398,767 | 892 | 5.50 s | 53 ms | 734 MB | 15 MB | 3.9 times | 1.9 times |
| flatdiv | 402,308 | 892 | 5.14 s | 77 ms | 736 MB | 16 MB | 2.9 times | 1.9 times |
| grouped | 399,498 | 982 | 252 ms | 68 ms | 52 MB | 15 MB | 2.0 times | 1.9 times |
| nested | 407,608 | 1,776 | 4.10 s | 1.55 s | 434 MB | 16 MB | 2.0 times | 2.0 times |
| small | 401,512 | 17,472 | 3.34 s | 464 ms | 249 MB | 42 MB | 3.4 times | 2.0 times |
| huge | 399,690 | 9 | 127 ms | 39 ms | 22 MB | 14 MB | 2.0 times | 1.9 times |
| brs | 399,648 | 1,774 | 5.88 s | 77 ms | 739 MB | 15 MB | 4.5 times | 2.0 times |
| br1 | 404,685 | 6,247 | 7.28 s | 170 ms | 33 MB | 20 MB | 3.5 times | 2.0 times |
| cjk | 562,669 | 1,504 | 543 ms | 233 ms | 119 MB | 28 MB | 2.3 times | 2.0 times |
| deepcjk | 572,612 | 2,728 | 5.53 s | 3.27 s | 707 MB | 33 MB | 1.9 times | 2.0 times |
| links | 401,232 | 8,324 | 2.49 s | 364 ms | 288 MB | 39 MB | 3.5 times | 2.0 times |
| divp | 399,729 | 2,480 | 468 ms | 217 ms | 79 MB | 22 MB | 2.4 times | 2.0 times |
| inline | 405,101 | 14,009 | 32.52 s | 336 ms | 30 MB | 26 MB | 3.9 times | 2.0 times |
| tables | 401,096 | 6,632 | 4.57 s | 226 ms | 162 MB | 22 MB | 3.8 times | 2.0 times |
| empties | 401,492 | 4,712 | 8.85 s | 115 ms | 246 MB | 20 MB | 3.9 times | 1.9 times |
| list | 400,109 | 894 | 351 ms | 173 ms | 20 MB | 15 MB | 2.3 times | 2.0 times |
| table | 399,714 | 2,547 | 408 ms | 86 ms | 68 MB | 17 MB | 2.7 times | 1.9 times |
| real | 399,542 | 3,580 | 3.66 s | 157 ms | 256 MB | 21 MB | 3.7 times | 1.9 times |

The 130 real pages together, in one process: 9.5 seconds and 568 MB before, 6.3 seconds and 73 MB after.
They are short, so most of their time is linear work.

## How each step grows, before and after

`n` is the page's size, `c` the children of one parent, `d` the depth of nesting, `v` the page's different values of an attribute.

| Step | Before | After |
|---|---|---|
| Metadata (`script[type=...]`, SwiftSoup's index) | n + v² | n |
| Preparing the nodes: the walk | c² for each parent | n |
| Preparing the nodes: loose text into paragraphs | c² for each div | n, plus the white space runs (below) |
| Scoring, and choosing the top candidate | n × d | n × d, at about a fifth of the price |
| Cleaning the article: the walk | c² for each parent | n |
| Cleaning the article: the byline check | paragraphs × their parent's text | n × d |
| Cleaning the article: conditional cleaning | n × d | n × d |
| Postprocessing: the walk | c² for each parent | n |
| Memory | every text read, kept to the end, and 54 KB a queried element | the tree, and about 2 KB an element |

## What is left, and what it would save

- **Depth.** The finder reads the whole text of each candidate, and of each div, section, table, and list it weighs, so a text is read once for each element around it.
  Mozilla's does the same; it is the algorithm.
  Measured: 44 nanoseconds for each byte at each level. Real articles lie 10 to 20 elements deep, so this is the largest part of a real page's time.
  A cheaper way would count each element's text once, bottom up, and keep the counts current as the tree changes: a cache that a later change to the port could leave stale, so it was not built.
  It would save perhaps half of a deep page's time.
- **White space between a div's blocks.** Each line break between two blocks of a div is a run of one text node, taken out on its own, and SwiftSoup moves the later children along each time: the square of the div's children, with a small price.
  12,800 paragraphs in one div: 0.15 seconds of 1.3 (local). The preprocessor's `<br>` pairs cost the same way: 0.57 seconds of 1.6 for 12,800 (local).
  Removing it needs one SwiftSoup call that takes many children out at once, which would have to copy SwiftSoup's own bookkeeping; not built. `mostSiblingSteps` bounds it.
- **The retries.** When the article found is under 500 characters, the finder parses the page again and searches with a rule fewer, up to four searches. A page built to fail three times costs four times its search.
- **Link density's cache never answers.** Its key is a hash of the element's whole text, compared with the last element's, so every call hashes the text and misses.
  It costs one more reading of each weighed element's text, about a tenth of a deep page's time. Making it answer could change an article (a cached density can be for another text length), so it was left.
- **Text lengths of the body and above survive a retry.** The lengths cached for elements outside the replaced nodes are the first attempt's. Kept as it was: output must not change.
- **SwiftSoup marks a node changed by walking to the document** on every attribute removal, even of an attribute that is not there; `cleanStyles` removes twelve from every element. About 6% of a large page's time.
- **Per element.** About 27 microseconds and 2 KB, spread over SwiftSoup's traversals, retain and release, and its lazily built attributes. No single cause.

## How Mozilla's Readability bounds its own work

- `maxElemsToParse` refuses a document with more elements. Its default is 0, no limit, for a caller to set.
  The port has it, with the same default, and TextMouth counts elements itself before the finder runs (`mostElements`).
- `nbTopCandidates` (5) bounds the list of best candidates, not the number scored.
- `charThreshold` (500) is the retry rule above.
- It has no limit on time or text. It relies on the browser's DOM, where a next sibling, a removal, and an insertion each cost one step; causes 2 and 3 are those calls on SwiftSoup, where they do not.
- The port adds cleaning that Mozilla's has none of (`cleanArticleChrome`: action lists, related sections, bylines, subscription boxes, image carousels). Cause 1 was in it.

## The new limits

| Limit | Was | Is | What it holds a page to |
|---|---|---|---|
| `longestPageCharacters` | 150,000 | 2,000,000 | A news page of 2.0 million characters: 0.8 seconds, 64 MB (local) |
| `mostElements` | 50,000 | 100,000 | 27 microseconds and 2 KB an element: 2.7 seconds, 200 MB |
| `mostSiblingSteps` | 1,000,000 | 1,000,000,000 | The white space runs above: about 0.6 seconds |
| `mostParentTextBytes` | 80,000,000 | gone | The byline check's cost, which is gone |
| `mostNestedTextBytes` | | 30,000,000 | The bytes of text under every element (depth, above): about 1.3 seconds |

- A page at every limit at once would take about 5 seconds, and four times its search if built to make the finder retry.
- A page that does not look like one that holds an article (the finder's own first check) is no longer searched at all; before, it was searched and the result thrown away.
- The iPhone has not been measured. Its processor is expected to be about this Mac's speed for one thread, and 300 MB to be within what an app may hold there.
- The tests run a debug build, several times slower, so the test of a page near the limit runs on GitHub only.
- These rest on the local pages named. The checker compares them with GitHub's `READERSPEED` lines, and lowers a limit that GitHub does not support.

## For the user to decide

**1. The limit.** Recommended: 2,000,000 characters of a page's text, which is about 330,000 words, with the three guards above.
A page of that size takes about a second and 64 MB. The old limit let through 25,000 words.
If you would rather be careful on the iPhone until it is measured there, 1,000,000 is half the time and memory.

**2. A page past the limit.** Recommended: read it whole, as now, and build no second finder yet.
A plainer finder would take the page's `article` or `main` element, or else the element holding the most paragraph text, and drop `nav`, `header`, `footer`, `aside`, and forms by their tags alone.
It would cost one pass.
It would lose what makes reader mode good on a news page: sidebars, comments, share bars, related links, and advertisements inside the article, which are known only by their class names and their link density.
It would also lose the removal of the title repeated as a heading, bylines, images that load late, and the second tries with fewer rules.
A page past 2 million characters is nearly always a whole book in one file, where the article is the page, and such a finder would remove little but could drop a chapter that sits outside the largest element.
If you meet real pages past the limit that need it, it is about 150 lines and a day.
