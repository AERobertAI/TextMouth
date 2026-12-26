# Import errors: braille files
<!-- id: import-errors-braille; keys: refusals, braille errors, Could not import, alert wording; src: TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Services/BrailleTranslator.swift -->

Part of [Import progress and errors](import-progress-and-errors.md).

The iPhone gives these sentences too, one more for a book that needs one of a Mac's own braille tables (see [Braille files](reads-daisy-and-braille.md#braille-files)), and two for [a translation that it had to abandon](helper-programs.md#textmouthbraille-the-braille-helper).

## Braille files that can't be read
<!-- id: braille-files-that-cant-be; keys: BRF, BRL, PEF, braille ASCII, Eurobraille, Unicode braille patterns, eight-dot, liblouis; src: TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Services/BrailleTranslator.swift -->

- A braille file that can't be read is refused with a sentence that says what is wrong, as in "Could not import “Emma.brf”.
  Reading its text failed: Line 12 holds “é”, which is not braille ASCII."
- The sentences are:
  - For a BRF or BRL file with something in it that is not braille ASCII: "Line 12 holds “é”, which is not braille ASCII."
    - Lines are counted from 1 by their ends.
    - What shows as nothing, or joins the character before it (white space, an invisible character, or a combining mark), is named by its code, as in "Line 1 holds the character U+00A0, which is not braille ASCII."
    - So is a control character, as in "Line 12 holds the control character U+0007, which is not braille ASCII."
    - The blank braille pattern U+2800 is named by its code too, as in "Line 1 holds the character U+2800, which is not braille ASCII."
  - For a BRF or BRL file read as Eurobraille, six-dot, with something in it that is not Eurobraille, the same sentence with the code's name: "Line 3 holds “é”, which is not Eurobraille."
  - For a BRF or BRL file read as Unicode braille patterns, with a byte that is no braille pattern: "Line 2 holds the byte 0xE9, which is not a Unicode braille pattern."
  - For a BRF or BRL file read in a seven-bit code, North American Braille ASCII or Eurobraille, with a byte above 0x7F that begins no valid character, which may be a file of eight-bit computer braille: "Line 2 holds the byte 0xE9.
    This file may be eight-bit computer braille, which TextMouth does not read."
    - The line and the byte let you find a single stray byte.
  - For a BRF or BRL file that begins with a UTF-16 byte order mark: "This file is in UTF-16, which TextMouth does not read as braille.
    Save it in UTF-8 to read it."
  - For a book that records braille file characters this TextMouth does not know, as a library written by a newer TextMouth can: "TextMouth has no braille file characters named “ascii-braillo-no-047-01”."
    The book is refused by name, never read as another code, since that would give wrong text with no error.
  - For a PEF file that is not well-formed XML, is not a PEF document, or has a row that is not braille, which is also what a Pentax photo named .pef gets: "This file could not be read as a PEF braille file.
    It may be damaged, or another kind of file."
  - For a PEF file in eight-dot braille, or a BRF or BRL file of Unicode braille patterns that uses dot 7 or 8: "This file is eight-dot braille, which TextMouth does not read."
  - For a file past a limit (see [What TextMouth reads](reads-pages-and-limits.md)).
    "This braille file holds more than 32 MB, the most TextMouth reads from one braille file.", "This file has more than 100,000 braille pages, the most TextMouth reads.", or "This file has more than 4,000,000 lines of braille, the most TextMouth reads."
  - For an eBraille book: [four of its own](reads-daisy-and-braille.md).
  - For a book that names a braille table this TextMouth does not have, as a library written by a newer TextMouth with more tables can: "TextMouth has no braille table named “en-xx.ctb”."
    - The same sentence refuses one of this Mac's tables that this Mac no longer has or that its check refused (see [Settings: the Braille tab](settings-braille.md)), named with "mac:" before its file name, as in "TextMouth has no braille table named “mac:el.ctb”."
    - A TextMouth from before it offered this Mac's tables reads every "mac:" name so.
  - For one of this Mac's tables that could not be checked, as when the braille helper failed: "TextMouth could not check this Mac's braille table “mac:el.ctb”: the braille helper failed.
    Try again."
    - The table is not refused, and trying again checks it again.
    - The other reasons are listed in [Settings: the Braille tab](settings-braille.md).
  - For a translation that TextMouth stopped on, for passing one of the helper's limits (see [Helper programs](helper-programs.md#textmouthbraille-the-braille-helper)): "TextMouth stopped the braille translation because it ran longer than 11 seconds."
    - The 11 seconds are the 10 allowed plus a share for the book's size.
    - The reasons are the watchdog's, listed under "Converting X was stopped because ..." in [Adding playlists, CUE sheets, and audio to convert](adding-audio.md#importing-audio-that-textmouth-converts).
  - For a translation that failed any other way, because the helper is missing, could not start, ended with an error, or wrote output that does not match what it was given: "TextMouth could not translate this braille."
