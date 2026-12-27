---
id: FMT40
title: eBraille (.ebrl)
kind: format
status: open
priority: P2
platform: both
assignee:
created: 2026-10-17
updated: 2026-12-08
found-by: the research of 2026-10-17
branch:
merged:
reason:
related: FMT20, FMT21
docs:
labels:
---

## Description

**FMT40 — eBraille (.ebrl).** Difficulty M · Impact 2 · The DAISY Consortium's eBraille 1.0 (August 2025): an EPUB-like ZIP of XHTML whose text is Unicode braille, with headings, lists, and tables as HTML, reflowable to any line length; HumanWare's displays began reading it in January 2026, and BARD still serves BRF. Read the package with ZIPFoundation and SwiftSoup, and its braille as FMT20 and FMT21 do. About 250 lines plus tests. Sample: none (no clearly free file).

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5873 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-06, orchestrator, 3 lines

User, December 6, 2026: "Somewhat smaller but I would like support for the new E-Braille package format for braille books", this week.
Samples named in the user's paste (unverified): APH's Treasure Island (`https://media.aph.org/app/uploads/2025/03/Treasure-Island-braille.ebrl`) and the NFB's Braille Monitor, both listed on the DAISY Consortium's eBraille page (`https://daisy.org/activities/standards/ebraille/`); the specification is at `https://daisy.github.io/ebraille/published/1.0/`.
The rendered view (FR78) could show an eBraille package's own XHTML.

### 2026-12-06, formats, 4 lines

Researched in `research/FORMATS-DEC7-2026-12-07.md` (formats, 48034fe48): read as a `.braille` book (no new format case), from the `.ebrl` or its folder, through `BrailleTranslator`'s back-translation with the table `a11y:brailleSystem` names.
Treasure Island (APH, on the DAISY page) was read: one 740 kB content document, "UEB" with no grade (14.8% of words are one-cell contractions, so contracted), 323 braille pages marked by processing instructions, no print page list.
Phases E1 (reader, 650 lines), E2 (import, 400), and E3 (the book's own cells to the display through macOS 27's `AXSpeechAttributeSSML`, after FR78, 400); all estimates.
Questions 1 to 3 of that page wait on the user: what the display shows, guessing the grade, and which pages Go to Page uses.

### 2026-12-07, ebrlreader, 1 line

E1 built on feature/ebraille-reader: EBraillePackage, EBrailleTableChoice, EBrailleReader (no import wiring). First train: all EBraille tests passed but one (the EBAE contraction share), fixed in 1bee10379 and not yet proven by a train.

### 2026-12-08, orchestrator, 1 line

E1 merged 5fe50c73b on December 8: the eBraille reader. Open: FU40 (no iPhone tests), questions 58-60, E2 (import) and E3.

### 2026-12-08, orchestrator, 1 line

E2 merged 977670606 on December 8: an .ebrl file, an .epub whose dc:format names eBraille, and an eBraille folder import as braille books, on the Mac and the iPhone. Open: B59 (web reload), FU44 (guards and extra reads), FU40, questions 33-35 and 58-60, and E3.

### 2026-12-26, neon-triage, at efb3a92ad (main), 1 line

Compared with the code on December 26, 2026 (0.6.14 and what has joined for 0.6.15), and not checked by anyone else. Done: E1 (eBraille reader: `TextMouth/Parsers/EBraillePackage.swift`, `EBrailleTableChoice.swift`, `EBrailleReader.swift`, commit `5fe50c73b`) and E2 (importing `.ebrl`, eBraille `.epub`, and eBraille folders on Mac and iPhone, commit `977670606`). Left: E3 (sending the book's own braille cells to a braille display through `AXSpeechAttributeSSML`).
