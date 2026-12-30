# Braille: the reading passes
<!-- id: braille-reading-passes-page; keys: read_braille, emphasis signs, EBAE fixes, UEB terminators, liblouis misreadings; src: TextMouthBraille/TextMouthBrailleLibrary.c -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What TextMouth's braille helper does to a book's cells around liblouis's own reading; the helper itself is in [Braille tables and the translator](imports-braille-tables.md).

## The reading passes
<!-- id: braille-reading-passes; keys: emphasis reading, italic, bold, typeform, terminator, liblouis misreading; src: TextMouth/Parsers/BrailleEmphasis.swift, TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

The reading passes: read_braille reads a record's braille through the pass of the code the table writes its emphasis in (uses_code, found by translating a probe as the writing side finds it, never by the table's name), and through liblouis alone for any other table.
Braille with no sign of the code reads byte for byte as liblouis alone reads it.
A pass gives each character the emphasis of the cell it came from (give_cells_emphasis, by liblouis's input and output positions, then read_kept_cells, the end the two passes share).
Where one rule read cells of different emphasis together, split_rule translates the cells of the word up to the change again and gives the rule's characters after the place the emphasis ends the emphasis after it.
So "can" in "can't", which contracted EBAE reads as one rule from ⠉⠄⠞, is italic and "'t" is not.

- `read_ebae` uses the surrounding cells to tell EBAE's italic and bold signs from print.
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
  So the words stay those liblouis read before the pass and only emphasis is added, but for the signs the context makes certain (sure_signs, which the safety net leaves out too).
  In both grades `ebae_signs_at` accepts ⠨ before a to j or before k with more letters or contractions ([EBAE](https://www.duxburysystems.org/codes/ebae_entire.pdf), II §10a).
  In contracted EBAE, `is_lower_word` recognizes the six lower signs for "be", "enough", "were", "his", "in" and "was" when only an italic or capital sign touches them (XIII §39).
  `is_italic_word` keeps the period of ".com" or ".exe" unless the sign closes a passage at its fourth word or later (II §10b).
  A word beginning with m follows the rules for [the micro sign](#the-micro-sign-and-an-italic-m).
  `counts_in_italic_passage` counts the words on either side of a dash or slash, even with no blank between them.
  A dash or an ellipsis alone adds no word, and a joined "to the" counts as two.
  Bold italic is ⠨⠸⠨, italic's sign before bold's (Braille Formats 2011, 5.1.4); liblouis's, bold's before italic's, is not read: more ⠨ after a word's sign than a passage's is left to liblouis.
  A bold passage is counted in print's words, since contracted EBAE joins "to", "into", and "by" to the word after them (joined_word in TextMouthBraille/TextMouthBrailleLibrary.c), and "and", "for", "of", "the", "with", and "a" to one another.
  It leaves to liblouis a ⠨ inside a number (the decimal point) or a contraction, and ⠨⠅ or ⠨⠂ standing alone (liblouis's "=" and ">").
  It leaves emphasis alone in computer braille between ⠸⠬ and ⠸⠱, where ⠨ is a period.
  It runs only for a table that reads ⠨ alone as punctuation (reads_cell_as_punctuation, in detect_codes): the Bharati tables, which also write italic as ⠨ before a word but read it as a letter, are read as before.

## The safety net of the reading passes
<!-- id: braille-safety-net; keys: keep_liblouis_words, certain signs, sure_signs, termination sign; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleEmphasisReadingTests.swift -->

- The safety net (keep_liblouis_words): leaving a sign out can still change how liblouis reads the cells around it, as "(" ⠶ and "be" ⠆ read together as "}" once the sign between them was gone ("(before" came back "}from").
  A record the pass left a cell out of is therefore also read by liblouis alone, but for the certain signs.
  Wherever the two readings differ in any character, liblouis's is the record's, with only its own emphasis: the words are liblouis's by construction, and a paragraph where the net fires has no emphasis from the pass.
  Double capitals are found anywhere in a word, and the termination sign is kept for liblouis, which reads it as nothing and keeps a word's parts apart.

## The UEB reading pass
<!-- id: braille-ueb-reading-pass; keys: read_ueb, terminator, whole-word contraction, emphasis terminator, review E1; src: TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

- `read_ueb`: liblouis reads UEB's indicators and their emphasis, but reads the cells just before a terminator (an indicator's prefix and ⠄, as ⠨⠄ for italic, after a cell that is not blank) as if they could not end a word.
  So a whole-word contraction there came back as the letter or sign its cell also is: "people" (⠏) as "p", "Knowledge" as "K", "can" as "c", "his" (⠦) as a double quotation mark, "were" as a prime, and "enough" as "en" (review E1).
  So the braille is read twice, unless `rewrite_ueb` leaves it as it is.
  As it is, for the emphasis liblouis reads, and as `rewrite_ueb` writes it, without its terminators, for the words, each cell taking the emphasis of the first character of its rule in the first reading and each character of the second reading the emphasis of its cell (give_cells_emphasis).
  Split where the emphasis ends inside one rule ("people's" is one).
  The indicators that begin emphasis stay for the second reading, which takes them as indicators as the first did.
- In both grades, `put_ueb_modified_group` reads a modifier before ⠣ and two or more letters ending in ⠜ ([Rules of UEB 2024](https://iceb.org/wp-content/uploads/2025/10/Rules-of-Unified-English-Braille-2024.pdf), §§4.2.5 and 4.3.4).
  It sets aside a place for the mark with a letter with dot 7, so capitals continue and no six-dot contraction can take the place.
  `settle_ueb_print` gives the joined letter its mark in "Hwǣr" and puts a combining double macron between the two o's in "spo͞on".
  A breve, circumflex or tilde can also span two letters.
  For other marks or longer groups each letter gets its own mark.
  The transcriber's own symbols and modifiers have no fixed meaning (§§3.26 and 4.2.1).
- `rewrite_ueb` also mends what contracted UEB's table misreads (B202), by the rules of UEB 2024 (2.6, 5.7, 6.5, 7.6, 10.4.3, 10.5), for a table that writes UEB's emphasis, reads the six word signs, and reads ⠰ and ⠄ as English does (`reads_letter_sign`).
  `fix_ueb_word` takes a word apart at its hyphens and dashes, beside which a word stands alone, and `fix_ueb_part` writes each part as liblouis reads it right:
  - ⠰ before a letter after a mark, a bracket, or an apostrophe: "e.g.", "word(s)", "DON'T";
  - "was", "his", "were", "enough", and an "ing" with no letter before it, spelled out;
  - a gap before a bracket or a slash, between a mark and a note's sign or a number (`is_mark_before_sign`, "home,*"), or after a hyphen: a blank that `drop_gaps` takes out of the print again.
  Words in grade 1 stay as they are (`is_ueb_grade_1`), and so does a bracket alone in quotation marks, `type "(" first` (`is_quoted_ueb_bracket`).
  Of three novels' 223,713 words, 142 were wrong before and 60 are, and none that was right is wrong now.
  In uncontracted UEB a word gets one gap alone, between a dash or a hyphen and a quotation that begins after it, "said—"But" (`put_uncontracted_ueb_word`).

## American computer braille
<!-- id: american-computer-braille; keys: B220, FU125, Computer Braille Code, caps lock, key legend; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleEbaeFixesTests.swift -->

- Before reading initials, `write_computer_braille` gives the cells of computer braille dot 8, or dot 7 for a capital, so that each comes back as its sign in braille ASCII.
  Caps lock ⠸⠜, emphasis ⠸⠡ and a shape ⠸⠫ can take the place of ⠸⠬, but the passage must end in ⠸⠱ ([Computer Braille Code](https://www.brailleauthority.org/cbc/cbc2000.pdf), §§3.6 and 11.2).
  A shape takes an end sign of its own.
  The k before the label of a key is left out (§§13 and 16).
  Each passage now has ⠸⠬ and ⠸⠱, so `touches_computer_braille` can keep contractions out of it.
  At a dash beside either indicator, `rewrite_words` reads the words on the literary side separately, so "with a" after an address keeps its space.

## The EBAE fix pass
<!-- id: ebae-fix-pass; keys: en_US.tbl, word signs, parenthesis, still, before, spacing fix; src: TextMouthProductionTests/BrailleEbaeFixesTests.swift, TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

- The EBAE fix pass (`fix_ebae_cells`): what contracted EBAE's table (liblouis's en-us-g2.ctb) misreads in a book set in it, as the user's Life of Pi BRF showed, is fixed in TextMouth's own pass over the cells before liblouis reads them.
  So the fix holds for any table that reads EBAE, the bundled or this Mac's, which TextMouth never edits.
  The pass only rewrites cells into cells that liblouis reads right, spaced apart or spelled in letters (which liblouis reads as it reads the contraction's letters in print), so the emphasis pass and its safety net read the very same cells.
  Measured on the Life of Pi's text through en_US.tbl, the words that did not match the print fell from 2.21 percent to 0.68 percent.
  - `read_braille` checks for EBAE emphasis signs with `uses_code` and for contractions with `table_emphasis.contracted`.
    It is set by reads_word_signs when the table reads each of the six cells ⠯ ⠿ ⠷ ⠮ ⠾ ⠁ alone as "and", "for", "of", "the", "with", and "a".
    Both grades get the fixes for numbers, marks and computer braille.
    With no memory the cells are read unfixed.
    The result goes to read_ebae and its safety net (keep_liblouis_words), which read it as given.
  - After initials, numbers and marks come the words, the cells between blanks.
    `fix_ebae_word` gives each the first fix that fits it, in this order, through the marks that open it (is_leading_mark) and before the marks that may end it.
    A dash divides a word in two beside a letter set apart by an apostrophe, "capt'n--he", or beside joined word signs, "us--with a friend".
    A word grows at most five times (a lone ⠌⠲ is spelled in seven cells from two), so the output buffer's 6 * n + 16 cells is room for any input.
  - split_word_signs: a run of two or more of the word signs ⠯ ⠿ ⠷ ⠮ ⠾ ⠁, each with the capital sign it may have, at least one of them not "a", and nothing but the marks that may end a word, is spaced into words.
    The pairs are ⠷⠮ "of the", ⠯⠮ "and the", ⠷⠁ "of a", ⠾⠁ "with a", ⠿⠮ "for the", and ⠾⠮ "with the", read as words where the table read the unit as "ofthe".
    A capitalized "the" and "a", ⠠⠮⠁, is the name Thea and is not split.
  - spell_still: ⠌⠲, which the table always read as "St.", with a capital sign or without and the marks that may end a word, is spelled "still" and its period, unless it can be "St.".
    A capital sign, and either the next word capitalized ("St. Paul") or the word before it a capitalized one that does not end a sentence.
    (follows_unfinished_capitalized_word: its last cell, before closing quotation marks and parentheses, is no period, exclamation mark, or question mark, as in "Main St.").
    A capitalized "Still." that follows a sentence's end, or is the whole record, is read as "Still."
  - `is_initial` and `is_numeral` (DR12): a letter with a full stop is an initial or an outline's letter where the words around it say so, and V, X, L, or C after "chapter" and the like is a numeral; both get ⠰.
    `M. Waldman` was `More. Waldman`, and `Go. Leave me.` stays.
  - spell_inside_word: `spell_be` spells ⠆⠋ and ⠆⠎ at the start of a word, or of its part after a hyphen, as "bef" and "bes" where more of the word follows: "befuddled" was "beforeuddled", and "besieged" "besideieged".
    `is_before_compound` keeps "beforehand" and "beforetime".
    `spell_before_apostrophe` spells a contraction before an English ending: "friend's" was "fr's".
    Each "ing" ⠬ after a word's first cell and before a hyphen or dash ⠤ is spelled out, since the table read ⠬⠤ as "±", so "moving-in" read "mov±in".
    `spell_compound` spells the shortform of a longer word, "aftermath" and "roundabout", and `part_letters` parts letters that only look like one: "armchair" was "armuchair".
  - `end_letter_signs` ends a letter sign's reach at a hyphen or a dash with a word after it (B338): "al-always" was "al-alw", and "vitamin C--that" was "vitamin C--t".
  - fix_word_between_marks: a word between two asterisks or underscores is read as if it stood alone; "*good*" was "*gd*" (B277).
  - spell_be_after_bracket: a "be" ⠆ after an opening parenthesis is spelled out, a shortform such as "because" whole.
    The table read the two cells as "}", so "(because it" came back "}can it".
  - Tests: BrailleEbaeFixesTests tests each rewrite, and each also reads the cells with liblouis alone and requires a different answer.
    The seeded BANA test in `BrailleEmphasisReadingTests` compares the words after allowing for µ and m, liblouis's "±" for "ing" before a hyphen, and known readings of the italic sign.
    For each lower sign in the test, it accepts only the word that sign stands for.

## The micro sign and an italic m
<!-- id: ebae-micro-sign; keys: µ, micro sign, is_sign_before_m_word, italic m, unit, put_mark; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleEmphasisReadingTests.swift -->

- The micro sign (the emphasis pass, is_sign_before_m_word): liblouis reads EBAE's italic sign before ⠍ as "µ", which made an italic "mama" "µama".
  In both grades the word is italic when the sign comes after any opening marks and ⠍ begins two cells or more before any mark that may end the word.
  A dash can start a new word, so an italic "mom" after a dash reads as "mom".
  An italic sign after a joined "to", "into" or "by" belongs to the next word (EBAE XIII §41c).
  The sign stays "µ" for a word of one letter, a word that follows a number ("5 µm", "10 µmol"), a sign inside a word ("km/µs"), and a ⠍ followed by the letter sign ⠰ (µm, µg, µs), the capital sign (µL, µA, µHz, µV), ⠐ ("µmother"), or the letters "mol".
  Where a micro unit with no number before it cannot be told from emphasis, it reads as emphasis.
  `put_mark` writes literary punctuation after µ.
  At the start of a paragraph, "µ." before another word has the same cells as the italic initial "m." and can read as that initial.

## Dashes and apostrophes in American and British braille
<!-- id: braille-dashes-apostrophes; keys: EBAE, British, B347, end_letter_signs, put_word_beside_apostrophe, ampersand, range; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouth/Parsers/BritishBraille.swift, TextMouthProductionTests/BrailleEbaeFixesTests.swift, TextMouthProductionTests/BritishBrailleTests.swift, TextMouthProductionTests/BrailleExportSignsTests.swift -->

- A double dash has four cells (EBAE I §6, British 4.3.6).
  Older American exports wrote three in "d——d".
  Before a letter sign `end_letter_signs` restores the fourth, since "com" cannot touch a dash (EBAE XIII §44, British 8.4.20).
  On export `settle_print` takes four typed hyphens as a double dash in American braille, and three as one dash in British braille.
  Where the British table writes one hyphen of "his --there" twice, `put_word` keeps one copy.
- The reach of a letter sign can cross a hyphen in "V-X".
  It ends at the dash in "X-Ray—but" or "&c.—it", where a gap lets liblouis read "but" or "it" as a word.
  The same gap keeps both cells of the dash before "his" and "was".
  The lower signs of "be", "enough", "were", "his", "in" and "was" cannot touch a dash (EBAE XIII §39).
  When liblouis drops a space on either side of the dash, `put_word` writes these words as they would appear beside a punctuation mark.
- In American braille `is_range_letter` gives both letters of "A–Z." their own signs (EBAE II §12a(4)).
  The s in "BBC's—a" belongs to the abbreviation and starts no range.
  After a dash the letters "ch" are spelled out because ⠡ means "child" (XI §36), so the T of "DON'T—ch" can keep its capital sign.
  In British braille the letter sign keeps a lowercase i or o distinct from the words I and O beside a dash (5.6.2).
  At a final stop `writeBeginning` takes the unsigned cell in "i—As." as a word (5.6.3).
  Before a name such as Smith the letter of "i—Z." can still be an initial.
- `put_word_beside_apostrophe` spells out rare forms such as "as'll" (EBAE XI §36b, British 8.2.3), also in capitals.
  Older British exports gave it the same cells as "z'll".
  A British export ends capitals with ⠠⠄ to keep the s lowercase in "YOU's" and "CD's—it" (5.2.2–3).
  `endsCapitals` leaves that terminator alone at a hyphen.
  British exports also distinguish "CD's-it" from "CD'S-it" (5.2.12).
  `end_letter_signs` keeps the letter sign on CD from turning "it" into x.
  Older exports gave both forms the cells of "CD'S-it".
  American exports end capitals before a lowercase 's or 'd when a word follows across a hyphen or dash, as in "CD's-friend" (NLS manual 15.8a).
  An initial or "ch." for "chapter" keeps the old spelling.

## EBAE's numbers and marks
<!-- id: ebae-numbers; keys: sign_numbers, mark_inside_word, number sign, brackets, initials, OWN_CELLS, reads_signed_numbers, B147; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleEbaeFixesTests.swift -->

In EBAE one number sign ⠼ holds for a whole number, its marks too (BANA's Rule VII.28.a), and liblouis writes numbers so but reads the digits after a mark as letters: 4,500.25 came back "4,ejj.be" (B147).

- `sign_numbers` rewrites each word's cells before liblouis reads them, in contracted and uncontracted EBAE: the number sign again after each mark, and the mark itself as a cell of TextMouth's own, its dots with dots 7 and 8 (`OWN_CELLS`).
  Such a cell comes back from liblouis as its dots ("\278/"), and `place_own_cells` puts the mark in that notation's place.
- After a hyphen or a slash a word is told from a number by the letter sign the rules ask for, and by its cells: "40-acre", "$20/hour".
- In contracted EBAE ⠼ is "ble" too: `is_number_after_letters` takes it for a number sign after a letter sign, after consonants alone ("MP3"), and where nothing but a number follows, unless the word ends in "bled", "bledness", or "blebee".
- `symbol_beside_number` reads the signs of money, inches, sections (§), and paragraphs (¶), which are letters in braille, and `is_lone_symbol` a £, ¢, or ¥ that stands alone, as in "the £ fell".
  Two numbers with nothing between them are a chapter and its verse ("6:9"), and `is_capital_ordinal_ending` keeps the ending of "21ST" and "5TH".
- `mark_inside_word` reads the brackets and marks inside a word, whose cells are digits or contractions too:
  - beside a number, "47(1)" and "-5";
  - between letters in uncontracted EBAE, where nothing is contracted: "a.m." came back "a4m.";
  - ⠲ in contracted EBAE, "dd" too (`is_full_stop`): a full stop before a capital sign or an apostrophe, after consonants alone, after a letter sign, and in initials ("Ph.D.", "sq.ft.", "5a.m.", "e.g.");
  - ⠶ in contracted EBAE, "gg" too (`is_bracket_among_letters`): a bracket where the word has one more to close than earlier words opened, so "letter(s)" and "u(ni)form", but "(two eggs)";
  - beside a hyphen, which neither "com" ⠤ nor "gg" ever touches: "(word)-word", "(pre-)war", "cat-(dog)";
  - ⠶⠆, which is ");" and not liblouis's own "}", unless its "{" came before (`is_semicolon_after_bracket`).
- It runs only for a table that reads EBAE's signs and reads back a number so rewritten (`reads_signed_numbers`), which leaves out grade 3 and Tamil, and not for a record that has dots 7 or 8 of its own.
  An opening single quotation mark ⠠⠦ before a dash has its own cell too, since the word sign "his" cannot touch a dash.
- Of 102 numbers and phrases that liblouis wrote, 96 read back right in contracted EBAE and 94 in uncontracted, where 44 did before.

## Contracted British braille
<!-- id: contracted-british-reading; keys: BritishBraille, inEBAE, ebaeTableID, en_GB.tbl, en-gb-g1.utb, ITALIC_BEGINS, British Braille 2004, B155; src: TextMouth/Parsers/BritishBraille.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouthProductionTests/BritishBrailleTests.swift -->

liblouis's contracted British table (`en_GB.tbl`, system bauk) writes British braille and reads it badly: 82 words in 100 of three novels came back right (B155).
The code shares its contractions, punctuation, and letter sign with EBAE, so `BrailleTranslator.translate` reads it with the contracted EBAE table, once `BritishBraille.inEBAE(_:)` has rewritten what the two write differently, by the rules of *British Braille* (2004): 99.9 in 100 are right so.

- Rewritten: the comma, decimal point, groups, and fractions of numbers; the signs for degrees, per cent, feet, and inches; passages in capitals; and italics, which become two cells the helper knows as its own (`ITALIC_BEGINS`, `ITALIC_ENDS`).
- A number sign right after a number begins the print's next group of digits, whatever stood between them, so 8/9/36 reads "8 9 36", and two that can be a time have its colon, "10:30" (`isTime`).
- Computer code between ⠠⠬ and ⠠⠬, whose digits and marks are its own (*British Braille* 2.7 and 5.3), becomes EBAE's computer braille (`writeComputerBraille`).
  The caret and grave accent come from the longer list in *Braille Computer Notation* (BAUK, 2006, table 1E, page 15).
  TextMouth 0.6.12 wrote braille ASCII there, which "://" ⠱⠌⠌ gives away.
- Uncontracted British braille (`en-gb-g1.utb`) goes the same way, with EBAE's uncontracted table (`BrailleTable.ebaeTableID`), since liblouis read "it," as "it1" and "Miss" as "Miß": of 8,113 paragraphs of a novel, 229 came back right before, and 8,086 so.
- Raised and lowered figures, ⠬ or ⠡ with lowered digits, and the signs × ÷ + = − (⠰ and a lowered sign) become cells the helper knows (`APP_CELLS`, B276).
  "Going.)" and "Bach," are the same cells, so `isIndexSign` takes ⠬ and ⠡ for an index only after a number, a unit, a formula's capitals, or letters with a letter sign, and before + or −.
- A gap on either side of a slash keeps word signs words: "in/out" read "in/ou".
- A gap before the ending 's lets a single letter stand for its word (British 8.2.3).
  ⠍⠄⠎ is "more's" and ⠰⠍⠄⠎, with the letter sign, is "m's".
  A dash ends a capital word (5.2.3), so `endsCapitals` leaves the two cells of a dash together in "IT'S—but".
- It is for reading alone, and for a book whose table is British: print is written with the British table, and a British book that was guessed as EBAE is read as EBAE, since the guess can't tell the two apart.
- Still misread: accented letters, and at times "1;" as "1/2".

## Measurements and limits of the passes
<!-- id: braille-passes-measurements; keys: measurements, fuzzing, sanitizer, random sentences, limits, accuracy; src: TextMouthProductionTests/BrailleEmphasisReadingTests.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

- Measured with random sentences read back from the braille liblouis wrote: contracted UEB changed words in 25 of 549 emphasized sentences before its pass and in none after it.
  Before the change to single italic words, the EBAE pass
  - gave liblouis's own words in every one of 153,000 seeded sentences, 60,000 plain sentences, and 360,000 random paragraphs, run under memory and undefined-behaviour checkers, and
  - read italic and bold in 79 percent (uncontracted) and 81 percent (contracted) of its seeded BANA-style sentences, where liblouis alone reads none.
  The net fired in 13 of 9,000.
- In 62 Project Gutenberg books, 9,427,163 words in 203,812 paragraphs, the single italic sign was tested on identical braille before and after DR10.
  The test used the writer's proposed signs for the HTML italics, before its check that would remove the signs.
  Wrong words fell from 23,771 to 20,586 in contracted American braille and from 20,145 to 15,316 in uncontracted.
  Every paragraph that had read correctly still did.
- In the same books written and read back with their emphasis checks on, B347 cut wrong words from 19,874 to 16,436 in contracted American braille and from 18,744 to 16,837 in contracted British braille.
  No word or paragraph that read correctly before read wrongly after.
- Limits:
  - Outside computer braille, a leading period written as ⠨ can read as italics, as in ".cat" or ".NET".
    Conversely an italic "doc" can read as ".doc", and an italic "knowledge" written as ⠨⠅ reads as "=".
  - liblouis's other misreadings of contracted EBAE are kept (DR12); and
  - a passage that crosses the 4,000-scalar cut still comes back plain after it.
