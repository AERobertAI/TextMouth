# Braille: the reading passes
<!-- id: braille-reading-passes-page; keys: read_braille, emphasis signs, EBAE fixes, UEB terminators, liblouis misreadings; src: TextMouthBraille/TextMouthBrailleLibrary.c -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What TextMouth's braille helper does to a book's cells around liblouis's own reading; the helper itself is in [Braille tables and the translator](imports-braille-tables.md).

## The reading passes
<!-- id: braille-reading-passes; keys: emphasis reading, italic, bold, typeform, terminator, liblouis misreading; src: TextMouthBraille/main.c, TextMouth/Parsers/BrailleEmphasis.swift, TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift -->

The reading passes: read_braille reads a record's braille through the pass of the code the table writes its emphasis in (uses_code, found by translating a probe as the writing side finds it, never by the table's name), and through liblouis alone for any other table.
Braille with no sign of the code reads byte for byte as liblouis alone reads it.
A pass gives each character the emphasis of the cell it came from (give_cells_emphasis, by liblouis's input and output positions, then read_kept_cells, the end the two passes share).
Where one rule read cells of different emphasis together, split_rule translates the cells of the word up to the change again and gives the rule's characters after the place the emphasis ends the emphasis after it.
So "can" in "can't", which contracted EBAE reads as one rule from ⠉⠄⠞, is italic and "'t" is not.

- read_ebae reads EBAE's italic and bold only where the sign is certain, and every word it reads is liblouis's own.
  Liblouis 3.39.0
  - reads EBAE's ⠨ before a word as a period before a to j (".cat"), as "=" before k, and as "µ" before m,
  - drops it silently before the other letters, which loses the emphasis,
  - drops bold's ⠸⠨ with its emphasis,
  - writes ">" for the sign it writes again after a passage, and
  - lets a passage run to the end of the paragraph.
  Its own EBAE writes a period before a word, "=", ">", and "µ" with those same cells, so the braille cannot tell them from a sign.
  Then strip_ebae_signs finds the signs as BANA writes them (the NLS Instruction Manual for Braille Transcribing, lesson 15):
  - ⠨ before a word,
  - ⠨⠨ before a passage with ⠨ before its last word,
  - bold's ⠸⠨ and ⠸⠨⠨,
  - the signs after opening punctuation, a dash, a slash, or a joined "to", "into", or "by",
  - the termination sign ⠠⠄, and
  - liblouis's own end signs.
  Next, may_strip leaves a sign out only where liblouis drops it anyway (find_strippable_signs: liblouis reads the sign and the cell after it, standing alone, exactly as it reads that cell alone).
  So the words stay those liblouis read before the pass and only emphasis is added.
  A sign before a to j, k, or m is left, and is the period, the "=", or the "µ" it always was, though a passage's last sign there still ends the passage.
  BANA's EBAE has no sign for bold italic, and liblouis's, bold's sign before italic's, is not read: more ⠨ after a word's sign than a passage's is left to liblouis.
  A bold passage is counted in print's words, since contracted EBAE joins "to", "into", and "by" to the word after them (joined_word in TextMouthBraille/main.c), and "and", "for", "of", "the", "with", and "a" to one another.
  It leaves to liblouis a ⠨ inside a number (the decimal point) or a contraction, ⠨⠅ or ⠨⠂ standing alone (liblouis's "=" and ">"; but in contracted EBAE ⠨⠅ ends an open italic passage as its last word, "knowledge").
  It also leaves to liblouis computer braille between ⠸⠬ and ⠸⠱ (a web or mail address, whose ⠨ is a period).
  It runs only for a table that reads ⠨ alone as punctuation (reads_cell_as_punctuation, in detect_codes): the Bharati tables, which also write italic as ⠨ before a word but read it as a letter, are read as before.
- The safety net (keep_liblouis_words): leaving a sign out can still change how liblouis reads the cells around it, as "(" ⠶ and "be" ⠆ read together as "}" once the sign between them was gone ("(before" came back "}from").
  A record the pass left a cell out of is therefore also read by liblouis alone, and wherever the two readings differ in any character, liblouis's is the record's, with only its own emphasis: the words are liblouis's by construction, and a paragraph where the net fires has no emphasis from the pass.
  Double capitals are found anywhere in a word, and the termination sign is kept for liblouis, which reads it as nothing and keeps a word's parts apart.

## The UEB reading pass
<!-- id: braille-ueb-reading-pass; keys: read_ueb, terminator, whole-word contraction, emphasis terminator, review E1; src: TextMouthBraille/main.c, TextMouthProductionTests/BrailleEmphasisReadingTests.swift -->

- read_ueb: liblouis reads UEB's indicators and their emphasis, but reads the cells just before a terminator (an indicator's prefix and ⠄, as ⠨⠄ for italic, after a cell that is not blank) as if they could not end a word.
  So a whole-word contraction there came back as the letter or sign its cell also is: "people" (⠏) as "p", "Knowledge" as "K", "can" as "c", "his" (⠦) as a double quotation mark, "were" as a prime, and "enough" as "en" (review E1).
  Braille that holds a terminator is read twice.
  As it is, for the emphasis liblouis reads, and without its terminators, for the words, each cell taking the emphasis of the first character of its rule in the first reading and each character of the second reading the emphasis of its cell (give_cells_emphasis).
  Split where the emphasis ends inside one rule ("people's" is one).
  The indicators that begin emphasis stay for the second reading, which takes them as indicators as the first did.

## The EBAE fix pass
<!-- id: ebae-fix-pass; keys: en_US.tbl, word signs, initials, still, before, micro sign, spacing fix; src: TextMouthBraille/main.c, TextMouthProductionTests/BrailleEbaeFixesTests.swift, TextMouthProductionTests/BrailleEmphasisReadingTests.swift -->

- The EBAE fix pass (`fix_ebae_cells`): what contracted EBAE's table (liblouis's en-us-g2.ctb) misreads in a book set in it, as the user's Life of Pi BRF showed, is fixed in TextMouth's own pass over the cells before liblouis reads them.
  So the fix holds for any table that reads EBAE, the bundled or this Mac's, which TextMouth never edits.
  The pass only rewrites cells into cells that liblouis reads right, spaced apart or spelled in letters (which liblouis reads as it reads the contraction's letters in print), so the emphasis pass and its safety net read the very same cells.
  Measured on the Life of Pi's text through en_US.tbl, the words that did not match the print fell from 2.21 percent to 0.68 percent.
  - The gate: read_braille runs it, as its first step, only when uses_code(emphasis, CODE_EBAE) holds, the table writes EBAE's emphasis signs (found by translating a probe, never by the table's name), and table_emphasis.contracted does.
    It is set by reads_word_signs when the table reads each of the six cells ⠯ ⠿ ⠷ ⠮ ⠾ ⠁ alone as "and", "for", "of", "the", "with", and "a".
    So uncontracted EBAE, UEB, and every other table are read as before; with no memory the cells are read unfixed.
    The result goes to read_ebae and its safety net (keep_liblouis_words), which read it as given.
  - How it goes: words are the cells between blanks, and fix_ebae_word gives each the first fix that fits it, in this order, through the marks that open it (is_leading_mark) and before the marks that may end it.
    A word that begins inside computer braille, holds its indicators ⠸⠬ and ⠸⠱, or lies between them is left as it is (touches_computer_braille), since no cell there is a contraction.
    A word grows at most five times (a lone ⠌⠲ is spelled in seven cells from two), so the output buffer's 6 * n + 16 cells is room for any input.
  - split_word_signs: a run of two or more of the word signs ⠯ ⠿ ⠷ ⠮ ⠾ ⠁, each with the capital sign it may have, at least one of them not "a", and nothing but the marks that may end a word, is spaced into words.
    The pairs are ⠷⠮ "of the", ⠯⠮ "and the", ⠷⠁ "of a", ⠾⠁ "with a", ⠿⠮ "for the", and ⠾⠮ "with the", read as words where the table read the unit as "ofthe".
    A capitalized "the" and "a", ⠠⠮⠁, is the name Thea and is not split.
  - split_initials: a word of single letters each with its period, at least two periods (the last letter's period may be left out), as ⠏⠲⠃⠲⠥⠲⠓⠲ for "p.b.u.h.", becomes one word for each letter, each with a letter sign first so that ⠏ is "p" and not "people", and the period.
    The table read the period between letters as "dd", and the print reads "p. b. u. h." with spaces, so "e.g." reads "e. g.".
    A word of one letter, a period, and more than one letter ("Addy", ⠠⠁⠲⠽) is no initials.
  - spell_still: ⠌⠲, with a capital sign or without and the marks that may end a word, is spelled "still" and its period, unless it can be "St.".
    A capital sign, and either the next word capitalized ("St. Paul") or the word before it a capitalized one that does not end a sentence.
    (follows_unfinished_capitalized_word: its last cell, before closing quotation marks and parentheses, is no period, exclamation mark, or question mark, as in "Main St.").
    A capitalized "Still." that follows a sentence's end, or is the whole record, is read as "Still."
    The table read ⠌⠲ always as "St."
  - spell_inside_word: the sign ⠆⠋ at a word's start (after a capital sign it may have), when more of the word follows and is no compound of "before", is spelled "bef", where the table read "before" and made "befuddled" "beforeuddled".
    The compounds are is_before_compound's: "beforehand" (⠓ and the sign for "and"), "beforetime" and "beforetimes", spelled "time" or "times" or as liblouis's own ⠐⠞ (with ⠎).
    Each "ing" ⠬ after a word's first cell and before a hyphen or dash ⠤ is spelled out, since the table read ⠬⠤ as "±", so "moving-in" read "mov±in".
  - The micro sign (the emphasis pass, is_sign_before_m_word): liblouis reads EBAE's italic sign before ⠍ as "µ", which made an italic "mama" "µama".
    In contracted EBAE (emphasis->contracted, so uncontracted EBAE keeps liblouis's reading) the sign stands as a sign, and the word is italic, when it begins its word, after the marks that open it, and ⠍ begins two cells or more before any mark that may end the word.
    The sign stays "µ" for a word of one letter, a word that follows a number (follows_number: "5 µm", "10 µmol"), a sign inside a word ("km/µs"), and a ⠍ followed by the letter sign ⠰ (µm, µg, µs), the capital sign (µL, µA, µHz, µV), ⠐ ("µmother"), or the letters "mol".
    Where a micro unit with no number before it cannot be told from emphasis, it reads as emphasis.
  - Tests: BrailleEbaeFixesTests tests each rewrite, and each also reads the cells with liblouis alone and requires a different answer.
    BrailleEmphasisReadingTests' seeded BANA test treats µ and m alike and leaves out the sentences liblouis alone misreads with "±", and its symbol sentences do not glue µ to a letter.

## Measurements and limits of the passes
<!-- id: braille-passes-measurements; keys: measurements, fuzzing, sanitizer, random sentences, limits, accuracy; src: TextMouthBraille/main.c, TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift -->

- Measured with random sentences read back from the braille liblouis wrote: contracted UEB changed words in 25 of 549 emphasized sentences before its pass and in none after it.
  The EBAE pass
  - gave liblouis's own words in every one of 153,000 seeded sentences, 60,000 plain sentences, and 360,000 random paragraphs, run under memory and undefined-behaviour checkers, and
  - read italic and bold in 79 percent (uncontracted) and 81 percent (contracted) of its seeded BANA-style sentences, where liblouis alone reads none.
  The net fired in 13 of 9,000.
- Limits:
  - an emphasized word that starts with a to j or k keeps liblouis's period or "=" and loses its emphasis, and one that starts with m does as well in uncontracted EBAE.
    (in contracted EBAE it is read as emphasis, except where it follows a number or is a unit written with a sign, the micro sign above);
  - liblouis writes a period before a word as ⠨ wherever the word begins and reads it back as nothing before a capital or a letter past j, as it reads a sign there, so such a period is read as a sign (".NET" is italic "NET", the words being liblouis's, which lose the period too);
  - liblouis's own readings of EBAE that are no emphasis sign are kept with their faults, such as "3.e" for 3.5; and
  - a passage that crosses the 4,000-scalar cut still comes back plain after it.
