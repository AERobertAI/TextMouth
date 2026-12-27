# What TextMouth reads: DAISY and braille books
<!-- id: reads-daisy-braille; keys: talking book, DTBook, NIMAS, BRF, BRL, PEF, liblouis; src: TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/XMLDocumentSniffer.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).

## DAISY books
<!-- id: daisy-books; keys: DAISY 2.02, DAISY 3, ncc.html, OPF, SMIL, clock value, reading order; src: TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+SMILParser.swift, TextMouth/Parsers/DAISYParser+OPFParser.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/FileImportService+IndexFiles.swift -->

- TextMouth reads DAISY books, versions 2.02 and 3, from the book's folder or a ZIP holding the book.
  On the Mac you can also open the navigation file (ncc.html or ncc.htm) or the package file (.opf) in the book's folder.
  On the iPhone, opening just the navigation file asks you to choose the folder with Import Folder… instead.
- If TextMouth can't unpack a text, SMIL or audio file of the book, or an audio file doesn't match the ZIP's checksum, it refuses the book.
  It names the file, as in "The file “text.html” in this book is damaged or incomplete: its compressed data could not be decoded.
  Get a fresh copy of the book, then import it again."
- A talking book in a ZIP can have [printed pages](reads-pages-and-limits.md#pages-in-daisy-books) even without a text file.
- A missing file or a link that leads to no file is skipped, with two exceptions:
  - Without a DAISY 3 text book's text file, the book is refused.
  - Without an audio file that a section plays, a talking book is refused and the file named, as in "The file “audio/03.mp3” in this book is damaged or incomplete: the book's package lists it, but it is not there.
    Get a fresh copy of the book, then import it again."
    A file of that name in another folder of the book is used instead, if there is one.
- A DTBook file on its own (.xml) imports as a book too, and so does a NIMAS package, which is a DTBook with its package file.
- A DAISY 3 book that holds several DTBook files is read in one order every time (since version 0.4.7): the package's reading order, else the order its SMIL files point at the files, else the order the package lists them.
  A file that none of these places comes last.
- In a DAISY 3 book a picture is read by its description or [the note that it has none](describing-pictures.md#where-a-description-shows), a link by its words, and a caption as a paragraph of its own.
- A DAISY 3 book's words are read as its file has them, so a number or a sign at the start of a paragraph is there.
  A numbered list reads each item's number, letter, or Roman numeral.
- What a DAISY 3 book's producer added, such as a picture's description, is read where it stands, after the picture and its caption.
- A line break begins a new line, in DAISY 2.02 too, and a DAISY 2.02 sentence keeps the number it begins with.
- A DAISY book's audio times may be written as clock values, as 0:02:43.650, as seconds, or, as SMIL allows, with a unit: "500ms", "38.228s", "2min", or "1h".
  Each unit reads as the time it names.
  A book's audio times are measured when it is imported, so a DAISY book gains them when it is imported again.

## XML files
<!-- id: xml-files; keys: DTBook, Word 2003 XML, PEF, root element, sniffing, refused; src: TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Services/FileImportService.swift -->

- TextMouth reads the start of each .xml file and names its kind by the element it begins with:
  - A DTBook goes to the DAISY reader.
  - Word 2003 XML goes to TextMouth's own Word 2003 XML reader.
  - A PEF braille file goes to the braille reader (below).
  - A TTML file is read as a [caption file](reads-text-files.md#caption-files-as-books), and an SSML file as [SSML](reads-text-files.md#ssml-files).
  - Any other XML is refused by name.

## Braille files
<!-- id: braille-files-read; keys: BRF, BRL, PEF, liblouis, Braille tab, table changed, Book Information; src: TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouth/Services/BrailleTranslator.swift; status: incomplete; issues: FMT40 -->

- TextMouth reads BRF files (.brf), BRL files (.brl), and PEF files (.pef), and BARD braille books of several BRF volumes (see BARD braille books, below).
- It translates them to print with liblouis, using the braille code chosen in the Braille tab of Settings (see [Settings: the Braille tab](settings-braille.md)), and the print becomes a text book like any other, so it reopens, searches, and keeps its place, bookmarks, and skipped headings.
- A book keeps the code it was imported with, through Remove from Library Only and adding it back too, so changing the setting never changes what an imported book says.
- A book read with one of this Mac's tables (see [Settings: the Braille tab](settings-braille.md)) also keeps the liblouis version of this Mac's tables, and if a macOS update changes them, TextMouth refuses to rebuild that book's text and keeps the text as it was, with this sentence.
  "This Mac's braille table “mac:fr-bfu-g2.ctb” changed from liblouis 3.34.0 to 3.35.0 since the book was read, so TextMouth keeps the book's text as it was."
- When this Mac's tables name no version now, it says the table "may have changed since liblouis 3.34.0 read the book" instead.
- A book that recorded no version is never refused for this.
- Each device keeps the version of the liblouis it read the book with, and is held to it.
  A table both apps carry, the four English ones, keeps none, and neither does British braille, which is read with one of them (below).
  A book read on an iPhone with another table keeps liblouis 3.39.0, the version inside the app.
  When the iPhone reads such a book again and its recorded version is another, as one a Mac read with VoiceOver's 3.34.0 is, it keeps the book's text as it was.
  It says "The braille table “mac:fr-bfu-g2.ctb” on this iPhone is liblouis 3.39.0, not liblouis 3.34.0 as when the book was read, so TextMouth keeps the book's text as it was."
- A table's stored value goes between a Mac and an iPhone as it is, and each device reads it with its own table of that name (see Braille settings in [Editing settings in config.json](config-json.md)).
- Book Info and Speak Info name the code, and Book Information's Braille Code pop-up reads one book again with another braille code (see [Book Information](book-information.md)).
- The iPhone reads BRF, BRL, and PEF books too, with liblouis inside the app, since an iPhone app can start no helper program.
  It reads with the table chosen in the Braille section of its Settings (see [The iPhone's Braille section](settings-braille.md#the-iphones-braille-section)), which offers the tables the app carries for many languages.
  Its Book Information has the Braille Code and Braille File Characters rows, which read one book again with another choice (see [Book Information](book-information.md#on-the-iphone)).
  A book from a Mac, sent in a TextMouth package or in a shared library, whose stored table is one of the Mac's own, is read with the iPhone's table of the same file name when the iPhone has one.
  When it has none, the iPhone refuses the book with "“NAME” needs “ru.tbl”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have.
  Add it on your Mac, then send the book here."
  The iPhone stops a translation by the same limits as the Mac, and one that runs 5 seconds past its limit is abandoned.
  Every later translation then says "TextMouth stopped the braille translation earlier because it took too long, and won't try again until TextMouth is closed and opened again."
- When a new version reads braille better, its first launch reads again, once, every braille book that gains by it, and your places follow their words (see [Braille books read again](book-packages.md#braille-books-read-again)).
- An eBraille book is read as described in eBraille books, below.

### Guessing the braille code when a book is added
<!-- id: guessing-braille-code-when-book; keys: EBAE, UEB, auto-detect, guessed table, guess switch, Braille tab; src: TextMouth/Parsers/BrailleCodeDetector.swift, TextMouth/Parsers/BrailleTableOrigin.swift, TextMouth/Views/Settings/BrailleSettingsView.swift -->

- Many BRF files are old transcriptions in English Braille, American Edition, the code before Unified English Braille.
  Read as Unified English Braille, such a book reads wrongly with no error, as "to the sea" reading "!the sea".
- When you add a BRF or BRL file and the Braille tab's code is contracted Unified English Braille, TextMouth checks the braille for the signs of English Braille, American Edition.
  If the book clearly shows them, it is read with TextMouth's own contracted table for that code, English Braille, American Edition, contracted (Grade 2), in place of the Braille tab's code.
  - TextMouth counts only signs that Unified English Braille dropped: "to" or "by" joined to the next word, and "ation" or "ally" inside a word.
  - Clearly means at least 40 words with those signs, at least one in 50 of all the book's words, and, of those, at least 5 words joined with "to" and at least 5 joined with "by".
  - Contracted British braille has the same signs, so a British book may be guessed as this code too: its words read, and the numbers that the two codes write differently don't, until you choose its own code in Book Information.
  - When TextMouth is unsure, nothing changes: the book is read with the Braille tab's code, and Book Information may still suggest English Braille, American Edition (see [Book Information](book-information.md)).
- The switch "Guess the braille code of new books" in the Braille tab turns the guess off (see [Settings: the Braille tab](settings-braille.md)).
  It is on by default.
- Only a book being added is guessed.
  A book already in the library keeps its code, and the launch's reading again of braille books never guesses.
- A PEF file is never guessed, and neither is a book read with a code other than contracted Unified English Braille.
- A guessed book's title and author, read from its title page, are read with the guessed code too.
- Book Info, Speak Info, and Book Information say the code was guessed: "English Braille, American Edition, contracted (Grade 2), guessed".
  Book Information can keep the guess or correct it (see [Book Information](book-information.md)).
- A guessed book that you remove with Remove from Library Only and add back keeps its code and the word "guessed", without a new guess.
  A book you chose a code for, in Book Information, is never said to be guessed.

### Braille file characters
<!-- id: braille-file-characters; keys: Braille ASCII, Eurobraille, Unicode braille patterns, U+2800, seven-bit, ascii-na; src: TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Models/BrailleFileCodeRecord.swift, TextMouth/ViewModels/BrailleFileCodeChoiceModel.swift -->

- A BRF or BRL file is read in one of three codes, which the book records:
  - North American Braille ASCII is the default and the code of nearly every file.
  - Eurobraille, six-dot (German-speaking countries) is the other seven-bit code.
  - Unicode braille patterns write each cell as a character from U+2800 to U+28FF, in UTF-8.
- TextMouth recognizes Unicode braille patterns by the file's bytes, from the first character after any blank lines in the first 64 KB, and reads such a file as them whatever the Braille tab says.
- It guesses nothing else, since every printable ASCII character is a cell in every seven-bit code: a file read in the wrong seven-bit code gives wrong numbers and punctuation, with no error.
- The Braille tab chooses the seven-bit code for the books you add from then on (see [Settings: the Braille tab](settings-braille.md)), and Book Information's Braille File Characters pop-up reads one book again with another code (see [Book Information](book-information.md)).
- A PEF always holds Unicode braille and needs no choice.

### Books that record no braille code
<!-- id: books-that-record-no-braille; keys: eight-dot, dot 7, dot 8, computer braille, UTF-16, refused, old books; src: TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BrailleFileCode.swift -->

- A book that records no code, as every book added before TextMouth recorded them, is read as North American Braille ASCII, unless its first character is a braille pattern, which can only be Unicode braille patterns: such a book is read as them.
- A BRF or BRL file of Unicode braille patterns that uses dot 7 or 8 is eight-dot braille, which TextMouth refuses.
  So is a file of eight-bit computer braille, and so is a file in UTF-16, each refused by name (see [Import progress and errors](import-progress-and-errors.md) for the sentences).

### What a BRF or BRL file holds
<!-- id: what-brf-brl-file-holds; keys: CR LF, form feed, 25 lines, tab, eight-dot PEF; src: TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BrailleCells.swift, TextMouth/Parsers/BrailleBookReader.swift -->

- A BRF or BRL file holds one character for each braille cell, in the braille file characters above, in upper or lower case for braille ASCII, with each line ended by CR LF, LF, or CR.
- A tab counts as one blank cell.
- A BRF ends each page with a form feed, and a BRF with none is cut into pieces of 25 lines to read its layout (see [Pages](reads-pages-and-limits.md)).
- A BRL has no layout, so each of its lines that is not blank is a paragraph, and it has no headings and no lists.
- A PEF file must be six-dot braille: eight-dot PEF is refused.

### Braille layout
<!-- id: braille-layout; keys: BANA Braille Formats, centered, cell 5, cell 7, indent, running head, print page; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift -->

- Headings, paragraphs, and list items are found from the layout, as BANA's Braille Formats (2016) lays it out.
- The width of a page is measured from the book's own pages: from the page numbers at the right margin where the pages have them, else from the longest lines.
  A few stray long lines, on up to one page in twenty, are left out of that measure, so they no longer widen the page and leave centered headings and page numbers out of their place.
- A centered line, or a centered run of lines, is a level-1 heading.
- A line at cell 5 is a level-2 heading, and a line at cell 7 is level 3.
- Paragraphs and list items are found from their indents (see Lists and divided words, below).
- Page numbers are left out of the text, so they are never spoken.
  A Roman numeral that ends the top line is a page number too, and is left out.
  One with no letter sign, as in UEB, counts only where the pages around it are numbered so, since "I" may be a word.
  Where each number stands depends on the book's layout.
  A book with print pages shows the print page at the end of the top line and the braille page at the end of the last (Braille Formats 2016, sections 1.11 and 1.15).
  A book without them, such as a BARD book, shows the braille page at the end of the top line (EBAE Rule III §16).
- A running head is left out of the text too.
  A running head is the line at the top of each page that repeats the book's title or the chapter's, with a page number at one end of it.
  TextMouth takes it for one only when its words repeat on three or more pages, so a line of the book's own text is never left out for looking like one.
  A head that changes from page to page only by a part or volume number, such as "life of pi. part1" and "life of pi. part2", counts as one head, and a line with no page number at either end is never taken for one.
- A page number at the left of the top line becomes the braille page number when the page's last line has none.
- Braille files, PEF files, and the volumes of a BARD braille book are read by one rule for the number line.
- A line that marks where a print page changes, a row of dashes with a number after it, is left out of the text, whether the number is Arabic or Roman, as in ";IX" for the print page ix.
- A chapter heading that stands on the line above its text is a heading.
  When one to three centered lines run straight into a line indented to cell 3, with no blank line between, they are a level-1 heading, as "Chapter 1" on the line above a paragraph.
  A row of dashes or other rule marks that sets the heading off is never part of its words.

### Lists and divided words
<!-- id: braille-lists-divided-words; keys: bullet, numbered list, nested list, verse, hyphen, line end, divided number, DR07; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleDividedWords.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift -->

These are read in a BRF, a PEF, and a BARD book; an eBraille book says itself what its lists are, and lists inside lists are kept there too.

- Items that begin in cell 1 and run over in cell 3 are a list when each begins with a number or a bullet, or when at least one runs over and none ends in punctuation.
  An item that begins two cells further in belongs to a list inside the one above it.
  Where such lists are laid out as Braille Formats 2016 asks, every item runs over in one cell, two to the right of where the deepest item begins, and each is read whole.
- Anything else laid out so stays paragraphs, since verse has the same margins; a list of full sentences with neither numbers nor bullets is read so.
- An item's own bullet is left out, and its own number stays and is spoken, as in "1. nets and rope".
  Formatted text puts its own bullet before each item.
- What is still missed: short items with neither numbers nor bullets run together in one paragraph, and a list right after a page filled to its end joins the paragraph before it.
  A verse whose lines run over and end in no punctuation reads as a list.
- A word divided at a line's end is one word again when the book has the whole word elsewhere, or a close relative of it, as "astonished" is of "astonishment".
  A compound that the book has elsewhere with its hyphen keeps the hyphen, as "self-control" does.
- In a long book that divides many words, a word whose two halves are both no words of the book is one word again too, as "pumpernickel" is.
- Any other word keeps its hyphen and loses the space, as in "after-noon": in a short book, or when the book has the word both ways or one of its halves as a word.
  A search for the whole word misses it there.
- A hyphen that stands for the end of a later word keeps its space, as in "two- or three-day trips".
- A number divided at a line's end is one number again, as in "1960-62".
- A web address divided after its own hyphen keeps the hyphen and loses only the space, and one divided by the line-continuation sign of English braille is whole again.
- A contents page is a list, without the row of dots between each title and its page number.

### Braille emphasis
<!-- id: braille-emphasis; keys: typeform, italic, bold, UEB, EBAE, emphasis end sign, TextMouthBraille; src: TextMouth/Parsers/BrailleEmphasis.swift, TextMouth/Services/BrailleTranslator.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

- TextMouth reads emphasis in Unified English Braille (UEB) and English Braille, American Edition (EBAE).
- In UEB, italic and bold come into the book's text as italic and bold, and both together as both.
- In UEB, underline, script, and the typefaces a transcriber defines come in as italic, the nearest thing the text holds.
- As in the other text formats, the marks that show emphasis are never spoken.
- Contracted (Grade 2) UEB reads a whole-word contraction just before an emphasis end sign as the word it is: "people" comes back as "people", not "p", and "his" as "his", not a double quotation mark.
- In both grades of EBAE, the italic sign before a word such as "cat", "kite" or "me" gives the word italics.
  In a passage of four or more italic words, the single sign comes before the last word.
- Some programs use that same sign for a period at the start of a word.
  Common file and address endings such as ".doc", ".exe" and ".com" keep their period.
  A less familiar ending may come through as an italic word instead.
- An equals sign on its own stays "=".
  A micro sign before a unit follows the [rules for American braille words](#english-braille-american-edition-words).
- Bold italic is read from the sign Braille Formats gives for the two together, italic's before bold's.
  The signs liblouis writes for it, bold's first, are not read as bold italic.
- TextMouth checks the words again after it recognizes these signs.
  If keeping the remaining emphasis would change a word, TextMouth reads the paragraph without it.
- Most of this Mac's tables are read as plain braille, since liblouis cannot read their emphasis back exactly.
- The EBAE reading applies to a table of this Mac's that writes EBAE's signs and reads the sign alone as punctuation, as its English EBAE tables do.
- TextMouth's braille helper tests each table for this when the table is used, so none is picked out by name.
- For a book already in your library, use **Redo Text Extraction** to get the new reading of italic words.
- Export writes a book's emphasis into braille in UEB, and in EBAE where the words read back unchanged (see [Exporting braille files](exporting-braille.md)).

### English Braille, American Edition words
<!-- id: english-braille-american-edition-words; keys: EBAE fixes, en_US table, numbers, decimals, initials, St., before, web addresses; src: TextMouth/Services/BrailleTranslator.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

- A book in contracted (Grade 2) English Braille, American Edition, read with a table that writes it, such as an English EBAE table of this Mac's, is read with fixes for what liblouis's own EBAE table misreads.
  Uncontracted EBAE gets the fixes for numbers, marks, brackets, and computer braille.
  Contracted Unified English Braille and contracted British braille have fixes of their own (below).
  Contracted Hungarian is read with fixes for its short words and endings, such as "kicsi", which came back as "kicsakis".
  Every other table is read as liblouis reads it.
- A number is read whole through its marks, as "4,500", "3.5", "10:30", "1/2", and "1960-62", where the digits after a mark read as letters, "3.5" as "3.e".
- So are a number after letters or beside a sign of money, "B12", "MP3", and "£25", a chapter and verse, "Hebrews 6:9", and a number beside brackets or a minus sign, "47(1)" and "-5".
- Words that EBAE writes joined are read as separate words: "of the", "and the", "of a", "with a", "for the", and "with the", where they read run together as "ofthe".
  This holds on either side of a dash too, as in "us—with a friend".
  A name such as Thea, which is the signs for "the" and "a" with a capital, stays one word.
- In contracted American and British braille, a double dash between letters such as "d——d" no longer adds "com" before the second letter.
  An opening quotation mark in "‘—I" stays distinct from "His", and the dash before "his" or "was" keeps both cells.
  A letter sign before a dash leaves the word after it whole, as in "X-Ray—but" and "&c.—it".
- In contracted British braille a letter sign tells "m's" from "more's".
- "ing" before a hyphen or dash is read as "ing": "moving-in", where it read "mov±in".
- Initials and abbreviations keep their periods, as in "p.b.u.h.", "e.g.", "U.S.", and "Ph.D.", where the table read each period between letters as "dd", or as 4 in uncontracted braille.
- Brackets inside a word are read as brackets, as in "letter(s)", "u(ni)form", and "(pre-)war", where the table read "gg" or 7.
  So are ");" and "(because", which it read as "}" and "}can".
- "St." and "Still." are told apart.
  "St." is read only where it stands before a capitalized word ("St. Paul") or after a capitalized word that does not end a sentence ("Main St.").
  Any other such sign is "still."
- An initial, or an outline's letter, is read as a letter where the words around it say that it is one: `M. Waldman`, `J. R. R. Tolkien`, `p. 12`, and `b.`, where the table read `More. Waldman`.
  Where nothing tells, as in `Go. Leave me.`, it is read as the word.
- A Roman numeral of one letter after "Chapter", "Part", "Book", "Act", "Scene", "Section", or "Volume" is a numeral: "Chapter V", where the table read "Chapter Very".
- A contraction before an apostrophe is read as its word: "friend's", "children's", and "must've", where the table read "fr's", "chn's", and "mst've".
  So are endings in capitals: "KING'S", where it read "KING'So".
- A letter beside an apostrophe is read as the letter: "get t' it", "capt'n", and "this'n", where the table read "get that' it", "capt'not", and "th'not".
- A quotation mark or a bracket that closes after a dash is read as the mark: "But I--" in quotation marks, which ended in "was".
- Single quotation marks are read as apostrophes, where the table read the opening one as a backtick.
- The signs for "before" and "beside" at the start of a longer word are read as "bef" and "bes", as in "befuddled" and "besieged", where the table read "beforeuddled" and "besideieged".
  "Befriend" is read right too, and "beforehand" and "beforetime" keep "before".
- A micro sign before a unit stays µ: "5 µm", "10 µmol", and units written with it, as µg, µs, µL, and µHz.
  An italic word of two or more letters that begins with m, and does not follow a number, is read as italic: "mama", and not "µama".
  A micro unit with no number before it cannot be told from such a word, so it reads as italic.
- Longer words that hold the sign of a shorter one are read whole, "aftermath" and "roundabout", and letters that only look like such a sign are letters: "armchair" and "Lloyd", where the table read "armuchair" and "Littleoyd".
- A word between two asterisks or underscores is read as the word: "*good*", where the table read "*gd*".
- Computer braille, in which American books write web and mail addresses and file names, is read sign by sign: "info@aph.org", where the table read "infoàphorg".
  A command can begin with capital letters, emphasis, or a picture of a key.
  You hear the name on the key, such as "ENTER".
  For other pictures you hear the letters the transcriber chose.
- American braille uses one sign for every accent, so "café" can read as "cafè".

### Contracted Unified English Braille words
<!-- id: contracted-ueb-words; keys: UEB fixes, en-ueb-g2, standing alone, a.m., e.g., brackets, http; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouth/Services/BrailleTranslator.swift -->

- A book in contracted (Grade 2) Unified English Braille is read with fixes for the cells that are a letter, a word, or a mark by what stands beside them.
- A letter after a period, a bracket, or an apostrophe is a letter: "a.m.", "e.g.", "Ph.D.", "word(s)", and "DON'T", where liblouis's table read "a.more.", "e.go.", and "DON'That".
- A word in brackets is the word: "(it)" and "(his)", where the table read "(x)".
- Marks inside brackets and quotation marks after a dash are read as marks: "(What a thing!)", where the table read "thingff)".
- A colon before a slash is a colon: "http://", where the table read "httpcc//".
- "ed" and "for" together inside a word are read as those letters: "Bedford", where the table read a circle, "B○d".
- Uncontracted Unified English Braille, and words written in grade 1, have the fixes for passages in capitals, raised and lowered numbers, and joined letters such as "œ" alone.

### Contracted British braille
<!-- id: contracted-british-braille; keys: British Braille, en_GB.tbl, U.K., EBAE table, 10 30, dates, macOS update; src: TextMouth/Parsers/BritishBraille.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Parsers/BrailleTableCatalog.swift -->

A book whose Braille Code is "English braille as used in the U.K., contracted (Grade 2)" is read with the table for English Braille, American Edition, once the numbers, capitals, and italics that the two codes write differently have been put in that code's signs.
Read so, 99.9 words in 100 of three novels that liblouis had put into braille came back right, and about 95 in 100 of the Braille Authority of the United Kingdom's own books.
With the British table itself it was 82 for both.
Uncontracted British braille is read the same way, with the uncontracted American table.

- Two numbers that stand together read as a time where they can be one, "10:30", and else with a space between them, "8 9 36" for a date, since the braille leaves out what stood there.
- Web and mail addresses and file names, for which British braille has a computer code of its own, are read sign by sign: "www.bbc.co.uk", where "+wwwddbbcddcodduk" was read.
  TextMouth reads and writes the caret and the grave accent in these addresses too.
- Raised and lowered numbers are read as such, "m²", "H₂O", and "10⁸", and so are the signs × ÷ + = and −.
- Accented letters still read wrongly, and so do a few longer formulas, such as "KMnO₄".
- The book keeps no liblouis version, so no macOS update stops it from being read again, and an iPhone reads it as the Mac does.
- Exports in this code are written with the British table.

### Titles and authors of PEF, BRF, and BRL files
<!-- id: titles-authors-pef-brf-brl; keys: title page, by, Unknown author, metadata refresh, first 64 KB; src: TextMouth/Parsers/BrailleTitlePage.swift, TextMouth/Parsers/BrailleFileReader.swift -->

- A PEF names its book's title and author in its head, and the import reads them from the first 64 KB of the file.
- A BRL names neither, so its book is titled by its file's name without the extension, and its author is Unknown.
- A BRF names them on its title page, if it has one, and the import and the launch read them there:
  - The title page is the first page with anything on it, and TextMouth reads its centered lines.
  - A line that holds the word "by" divides the title from the author: "Life of Pi" above "by Yann Martel", or "Life of Pi by Yann Martel" on one line.
    "By" is read as a braille word, spelled in both codes and as its own sign in English Braille, American Edition.
  - A title page with no "by" names a title only when it has three or more centered lines and a rule line that sets the title off.
    A page that is only a part title, a chapter heading, and an epigraph names nothing, so a chapter saved alone keeps its file's name.
  - What the page names, with no title or no author, leaves that one as it was: the file's name or Unknown.
  - The title and author are read with the book's own braille code, and they are never longer than a title could be: anything over 200 characters is a paragraph, not a name.
  - A title or author you changed yourself is never replaced.
    For a book added before TextMouth kept a record of your edits, the launch fills in only an author that says Unknown, and leaves the title alone.

### BARD braille books
<!-- id: bard-braille-books; keys: BARD, .bopf, braille package, volumes, NLS BARD Braille Package, Volume 1, spine, Import Folder; src: TextMouth/Parsers/BardBraillePackage.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Models/Book.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+IndexFiles.swift -->

- A BARD braille book is a braille book in volumes, as the BARD service gives it: one BRF file for each volume, and one package file ending in .bopf that names the volumes, puts them in order, and describes the book.
  Finder calls a .bopf file an "NLS BARD Braille Package".
- TextMouth imports the volumes and their package as one braille book, whichever you give it:
  - the ZIP of the download, with Open Book…;
  - the folder it unpacks to, with Import Folder…;
  - or, on the Mac, the .bopf file itself, with Open Book…, in which case TextMouth keeps the volumes the package lists, from beside it, and nothing else of the folder.
- On the iPhone, open the BARD ZIP or choose the folder with Import Folder… in Add to Library.
  If you choose the .bopf alone or send it from another app, TextMouth asks for the folder because the package file holds no volumes.
- The volumes are read in the order the package gives, and each begins with a level-1 heading, "Volume 1", "Volume 2", and so on, in English whatever the book's language.
  The book's own headings sit one level below, so its level-1 headings are level 2, and none is deeper than level 6.
- Its title and author come from the package, not from a title page, and its publisher, date, language, and identifier are kept with the book, as an EPUB's are.
- Its braille code comes from the package, whatever the Braille tab says, and is never said to be guessed.
  - English Braille, American Edition, contracted (Grade 2) or uncontracted (Grade 1).
  - Unified English Braille, contracted (Grade 2) or uncontracted (Grade 1).
  - For any other code, or none, the book is read as any BRF is, with the Braille tab's code or the guess described above.
- The width of a page is measured from the volumes' own pages (see Braille layout, above), and never taken from the package, whose line length need not be the width the braille was laid out in.
- Its pages are named by their braille page numbers, which run on across the volumes, and each volume's front pages are numbered in Roman numerals (see [Pages](reads-pages-and-limits.md)).
- A ZIP and its folder are one book: whichever you add second is found a duplicate of the first (see [Duplicate books](duplicate-books.md)).
- A volume that the package lists and the book lacks, an empty volume, or one that is not braille in the book's code is refused by name, as in "The file “NAME.brf” in this book is damaged or incomplete: the book's package lists it, but it is not there.
  Get a fresh copy of the book, then import it again."
- A ZIP with two package files side by side is refused, since no one book is meant: "The file “NAME.bopf” in this book is damaged or incomplete: it is one of 2 package files at the same level, so no one book is meant.
  Get a fresh copy of the book, then import it again."
  NAME is one of the two; the number is how many stand at that level.
- The volumes together are held to the 32 MB limit of a braille file (see Braille file limits, below).

### eBraille books
<!-- id: ebraille-books; keys: eBraille, .ebrl, braille EPUB, grade guessed, braille display, org.daisy.ebraille; src: TextMouth/Parsers/EBrailleReader.swift, TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/EBrailleTableChoice.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+WebSource.swift; status: incomplete; issues: FMT40, FR79 -->

- An eBraille book is a braille book in one .ebrl file, or in a folder with the same files, whose braille is in web pages.
  TextMouth imports one as a braille book, on the Mac and the iPhone:
  - an .ebrl file, with Open Book… or Files;
  - an .epub that says in its own package that it is eBraille, kept in the library as .ebrl; a plain .epub stays an EPUB;
  - an eBraille folder, with Import Folder…, which packs it into one .ebrl file in the library;
  - on the Mac, the folder's package.opf or index.html chosen with Open Book…, which imports the whole folder as Import Folder… does (see [Adding books](adding-books.md#a-books-index-file)).
- eBraille's index.html, its entry page, is told from any other web page by the link eBraille 1.0 requires in it (section 8.2): a link to its package, whose type is that of a package document.
  A web page named index.html that has no such link imports as the web page it is.
- An eBraille package.opf is no longer taken for a DAISY book.
- The iPhone is given only the file chosen, so it refuses the package.opf or index.html of an eBraille book, and says to choose its folder with Import Folder….
- The braille code comes from the book, whatever the Braille tab says.
  A book that names no code, though eBraille requires one, is read with the table the Braille tab names.
  When the book names its code and grade, that table is used and the book is never said to be guessed.
  When it names a code but no grade, TextMouth guesses the grade from the braille, and Book Information's Braille Code says "guessed" (see [Book Information](book-information.md)).
- Its title, author, publisher, date, language, and identifier come from the book, and its pages are the print pages when the book marks them, or else its braille pages.
- An eBraille book has no braille file characters to choose.
- A book that does not read is refused in its own words (see eBraille books that can't be read, below).
- The braille display shows VoiceOver's braille of the print text, not the book's own cells; showing them is planned (FMT40).
- A book added from a web address that is an eBraille .epub reloads with Reload from Web like any other: the reload takes that .epub for a braille book, as the import did, so it is not refused as another kind of file.

### eBraille books that can't be read
<!-- id: ebraille-books-that-cant-be; keys: eBraille, .ebrl, ZIP archive, package.opf, braille code, eight-dot; src: TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/EBrailleReader.swift -->

- An eBraille book (.ebrl, an eBraille .epub, or an eBraille folder) that can't be read is refused in four sentences of its own, which name no EPUB, and nothing is left in the library:
  - For a file that is no ZIP archive: "The eBraille file could not be opened as a ZIP archive."
  - For a book with no package document: "The eBraille book is missing its package document (package.opf)."
  - For a book in a braille code TextMouth has no table for, naming the first as the book writes it: "This eBraille book is written in the braille code “UEB grade2”, which TextMouth has no table for."
  - For a book whose pages hold no braille: "This eBraille book holds no braille to read."
- A book in eight-dot braille gets the eight-dot sentence of a BRF, above.
  A book that lists no reading order, or lists a page that is not in it, gets the sentence any damaged book gets.
- The iPhone refuses a book that needs one of a Mac's own tables as it does a BRF (see Braille files, above).
- A book whose package holds more than 20,000 files, or more than 2 GB once unpacked, is refused with the two sentences an EPUB gets (see [Import progress and errors](import-progress-and-errors.md#a-book-package-that-is-too-large)).

### Braille file limits
<!-- id: braille-file-limits; keys: 32 MB, page limit, row limit, refusal; src: TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BrailleBookReader.swift -->

- A braille file of more than 32 MB is refused, and so is one of more than 100,000 pages or 4,000,000 lines (see [Import progress and errors](import-progress-and-errors.md) for the words of each refusal).

### The braille helper process
<!-- id: braille-helper-process; keys: TextMouthBraille, helper, separate process, timeout, hang; src: TextMouth/Services/BrailleTranslator.swift, TextMouthBraille/main.c -->

- On the Mac, liblouis runs in a separate process that TextMouth watches, never inside TextMouth, so a hang or a crash in liblouis costs that process and never TextMouth or the import.
- [Helper programs](helper-programs.md) gives its limits.
