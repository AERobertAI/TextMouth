---
id: FMT40
title: eBraille (.ebrl)
kind: format
status: done
priority: P2
platform: both
assignee:
created: 2026-10-17
updated: 2027-01-02
found-by: the research of 2026-10-17
branch:
merged:
reason: Done; what is left has its own issue, named in the comment of January 1, 2027.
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

### 2026-12-28, orchestrator, at d8c7d4cde (main), 8 lines

**E3, first look at VoiceOver's braille line** (GitHub's Mac, macOS 27.0.1, December 28, 2026; a small test app of its own, `lab-cells`). VoiceOver's braille panel comes up there without a display, and its dots can be read from a picture, so what a display would get can be tested now.

- The table was VoiceOver's own choice for English, uncontracted: "Open the next window btn", "The knowledge of braille".
- Braille characters in a text come out as blank cells: a text that said only `⠵⠑⠃⠗⠁`, and the lines of a text view.
- Speech in a text view works as Apple's header says: each line held cells alone, with the words to speak in `AXSpeechAttributeSSML` (`accessibilityAttributedString(for:)`), and VoiceOver said "Line two" in 0.26 seconds. Given through SwiftUI's label the attribute was lost: the cells took 1.36 seconds, as without it.
- In a web page `aria-braillelabel` reaches the display in place of the words: the panel printed the label's cells under the line, but the line's dots for them were blank too.

So the way planned for E3 gives an empty line with that table. Whether other tables keep the cells is being tried (`lab-tables`). VoiceOver's own Braille Access opens BRF files from a folder it makes, "BRF Files" in iCloud Drive (Apple's VoiceOver guide for macOS 27); the guide doesn't say whether it shows their cells as they are, nor whether a file put there by another app opens.

### 2026-12-28, orchestrator, at d640df9f6 (main), 5 lines

Which tables keep braille characters: macOS brings the tables of five translators. VoiceOver's own choice for English gives blank cells for them (measured, see above). The liblouis tables have a rule that keeps each character as its cell (`braille-patterns.cti`, taken in by 159 of their files, among them `en-ueb-g1.ctb` and `en-us-g1.ctb`; read in the files, not measured with VoiceOver).

`AXBrailleTable` gave no table at all to an interface test's process on GitHub's Mac, so the list by translator is still missing. It wouldn't settle the design either: the interface names a locale's default table, not the one that the listener chose.

So E3 as a text of braille characters could only be a choice that is off by itself. The two checks with the user's own display (`humanQuestions/2026-12-28.md`) come first.

### 2027-01-02, orchestrator, at dc97f93ab5 (main), 2 lines

eBraille books are read on both apps, with the choice of table (5fe50c73b, 977670606; `EBrailleReaderTests`, `EBrailleImportTests`, `EBraillePackageTests` and two more).
Left: running heads are spoken on every page and an untitled page isn't named by its label (FU171); and the book's own cells on a braille display, which waits for the user's check (FR135).

### 2027-01-02, orchestrator, 1 line

Closed as done: Done; what is left has its own issue, named in the comment of January 1, 2027.
