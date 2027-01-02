import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// Which formats write page markers into a book's content.md, and the
/// version of each one's page reader (PG09). A book records the version that
/// wrote its content.md (`Book.pageReaderVersion`); at launch, while the
/// launch re-read is switched on (`launchRereadIsOn`, on since PG16), a book
/// whose format has a newer page reader than the one recorded, or none, is
/// read again from its file so that it gains its pages
/// (`LibraryViewModel.booksNeedingCacheUpdate`), unless its text was
/// changed, which is kept as it is.
///
/// A format that gains pages later adds its line here (braille, PG12; plain
/// text's form feeds, PG13), which reads again only its own books, without
/// another pass over the rest of the library (V07). A format whose page
/// reader changes
/// raises its own version in the same way. Its books stamped by the reader
/// before, which read their pages (`notesSuccess(_:)`), are then read again
/// without PG16's compare (V05), so the bump keeps no copy of their text;
/// books from before pages, and books whose stamp notes a failure, are
/// compared as ever.
enum PageReaderVersions {
    /// The version of `format`'s page reader; nil for a format that writes
    /// no page markers. Each format's page reader started at "1.0.0" when
    /// the format gained its pages.
    ///
    /// The formats of the document readers (`.rtf`, `.rtfd`, `.doc`, `.odt`, and
    /// `.wordml`, PG11) gained their pages in the same release as EPUB, HTML,
    /// PDF, DOCX, and DAISY. Braille (PG12) and plain text (PG13) gained
    /// theirs later, each with a case of its own and its own version, which
    /// reads again only its own books (V07).
    ///
    /// EPUB is at "1.0.8", and HTML at "1.0.10" (below). At "1.0.1" the HTML converter they
    /// share stopped leaving a page-break element's number in the label of a
    /// heading that holds one ("Part 9Two" is "Part Two"), which changed the
    /// reading text of the books that have such a heading and of no others.
    /// At "1.0.2" a label that is only the word "Page" names no page
    /// (`MarkdownPageMarker.namesNoPage`), and an EPUB page list that labels
    /// none of its pages, such as one whose only entry is the id it links
    /// to, is passed over (`EPUBParser.readPageList`). That changes the
    /// pages of the books that have either, and their reading text only
    /// where such a book's page-break element holds its page's number,
    /// which is then the page's label and no longer read (ST02). At "1.0.3"
    /// a label's leading word "Page" is taken off ("Page 12" is the page
    /// "12", MarkdownPageMarker's normalization), so a number a page-break
    /// element holds under such a label is its page's own and no longer
    /// read. Every format's labels lose the word whenever their content.md
    /// is read, so only these two formats are read again: only their text
    /// can change. At "1.0.4" a picture alone in a table cell stays in the
    /// text, which a table read with commas had lost (B171). HTML's "1.0.6"
    /// and MOBI's "1.1.3" are for the same change, and a book without such a
    /// table is not read again for it (`cellPictureReaders`). DAISY's "1.0.2"
    /// brings it too. At "1.0.5" a picture above its caption no longer ends
    /// its row after the comma (B195), as at HTML's "1.0.7", MOBI's "1.1.4",
    /// and DAISY's "1.0.3". Those versions also say of a picture that it has no
    /// description (FR62), one described by its file's name alone too (FU116).
    /// They come with a numbered list's own numbers (FU113) too. Only a book
    /// whose stored text has such a row, such a picture, or a numbered list is
    /// read again for them (`changeToldByText(of:)`). The following versions
    /// keep a list's letters and Roman numerals (FU127), so only a book with
    /// a numbered list needs its source when that alone has changed, and is
    /// read again if the source letters one (`mayLetterLists(in:)`). They also
    /// read nothing for a line's end inside Chinese or Japanese, whatever tags
    /// stand beside it (FU96), so a book whose stored text has a space there
    /// is read again (`mayJoinLines(_:)`). At EPUB's "1.0.8" a picture in the
    /// reading order is read by the text its package names for it, which was
    /// left out without a word (B442). Nothing in the stored text tells, but the
    /// package does (B482). It also leaves out ruby's notes and the words in
    /// place of a film, a recording or a script (FU146), as do HTML's "1.0.10",
    /// MOBI's "1.1.7" and DAISY's "1.0.7" (`quietReaders`, FU148).
    ///
    /// A picture without a description that stands in a heading keeps its place
    /// below it since B195, which raised no version: no words change, and no
    /// stored text tells that it lacks one, so every book would be read again.
    /// Describe Pictures finds it in the book's file and writes the text anew,
    /// so a book from before needs nothing else.
    ///
    /// Copy protection (B28) raised no version of EPUB's: a chapter TextMouth now
    /// refuses as encrypted was read as gibberish before, and a book read
    /// again keeps its text when the reading fails, so a new version would
    /// read every EPUB again to change no book's text. A protected book is
    /// refused when it is imported.
    ///
    /// HTML's version is ahead of EPUB's. At "1.0.5" an HTML book can be read
    /// in reader mode, its article alone (`HTMLReading`, FR67): a book that
    /// records no reading is read whole, as before, so each HTML book is
    /// read again once and its content.md is byte for byte as it was.
    /// At "1.0.8" an HTML book still at "1.0.5" set to Article only
    /// gets the longer, repeatable search (FU23, FU36). At "1.0.4"
    /// the decoder every plain
    /// text and HTML book goes through (`TextFileDecoder`) recognizes UTF-16
    /// in an alphabet and in Chinese, Japanese, and Korean, and UTF-32,
    /// written without a byte-order mark, and reads an HTML file that
    /// declares ISO-2022-JP in it, unless the book recorded its encoding.
    /// That changes what a book of an HTML file in one of those makes, and no
    /// EPUB's, which has its own readers; so each HTML book is read again
    /// once, its content.md byte for byte as before unless it is one of
    /// those. A web archive's page and a .doc that is a web page keep the old
    /// steps (`TextFileDecoder.Evidence.legacy`), since they have no such
    /// version to raise.
    static func current(for format: BookFormat) -> String? {
        switch format {
        case .epub, .html:
            return quietReaders[format]?.now
        case .pdf:
            // Every PDF imported was stamped "1.0.0" until text recognition
            // gained the lines whose letters touch, small print, and other
            // scripts (B56, B224), which only a scan's pages gain. So
            // no PDF is read again for "1.1.0" by itself (`offeredReaders`):
            // the listener is asked as a scan opens (FU98). At 1.1.1
            // only a changed reading from the printed text replaces it.
            return printedPDF.now
        case .daisy:
            // DAISY started at "1.0.0" with PDF. At "1.0.1" a DAISY 3 book
            // of several DTBook files numbers a page that holds no words by
            // its place in the whole book (1, 2, then 3, 4), where each file
            // began again at 1. The same bump fixes the order those files are
            // read in (the spine's, else the order its SMIL files point at
            // them, else the manifest's, where a dictionary's changed from
            // launch to launch). Every stamped DAISY book is read again once;
            // only a book of several DTBook files with a wordless page after
            // an earlier page, or one whose files were read out of order,
            // makes another text. The rest read byte for byte as before. At
            // "1.0.2" the words of a DAISY 3 book are written as literal text
            // (B201): a number, a sign, or a word in brackets that Markdown
            // took for its own is read, no asterisks of emphasis are, and a
            // heading or a list is found however the file breaks and indents
            // its lines. A line break is one, and a numbered list reads its
            // numbers. A producer's note is read where it stands (B207).
            // Pictures and links are read by their words alone (B194), a
            // caption is a paragraph of its own, and a picture alone in a
            // table cell stays in the text (B171). Every stamped
            // DAISY book is read again once more; a DAISY 2.02 book gains such
            // a picture, its line breaks, and a sentence's own number. "1.0.3"
            // is for a picture above its caption (B195, as EPUB's "1.0.5"), and
            // "1.0.4" for a numbered list's letters (FU127) and for lines that
            // end inside Chinese or Japanese (FU96, and B360 for DAISY 3).
            // "1.0.5" keeps a DAISY 2.02 block's words together across
            // tags (B365), and the heading of a chapter named only by its
            // page's number and the description of a picture that begins a
            // page, and leaves out the number under an entry that says
            // "Page 12" (FR113). It also puts the sentences of a paragraph or
            // a heading together that the recording points at one by one
            // (B373). A stored space can be the printer's or the author's,
            // so compare candidates before replacing any text.
            return quietReaders[format]?.now
        case .docx:
            // The DOCX reader follows the policy every document reader of
            // TextMouth follows: hidden text (w:vanish) is not read, a
            // text box written twice is read once, and the footnotes and
            // endnotes are read after the text. Every .docx book is read
            // again once ("1.1.0"). At "1.2.0" the toggle rule for hidden
            // text takes in a table style's own w:vanish and the document
            // defaults' (not a table style's conditional formatting), so
            // every .docx book is read again once more. At "1.3.0" a symbol
            // (w:sym) and text typed in a symbol font (U+F020 to U+F0FF) are
            // read through the tables by font that the Word 97 reader uses,
            // so every .docx book is read again once more. At "1.4.0" a line
            // break (w:br) is a line's end, as in an EPUB, where it was
            // written as the end of a wrapped line. That reads as a space, so
            // only a Chinese or Japanese document, whose lines would run
            // together (B159), was read again for it. At "1.5.0" a picture is
            // read as its description (DR35), or says that it has none (FR62),
            // and a table style's symbol font is read as its signs (DR20), so
            // every .docx book is read again once more. At "1.6.0" the space at
            // either end of a link's words stays, without which they ran
            // together with the words beside the link (B344), and a list's
            // numbers, the cells after a wide one, and a field's link are right
            // (B345). Only a book whose text has a link, a numbered list, or a
            // table is read again for it (`changeToldByText(of:)`), and its text
            // is written only where it changed.
            // As in Word 97, WordML, rich text, OpenDocument and slides,
            // the next patch removes Office's localized picture notes (FU118).
            // After equations, follow Word's own names for its parts (B459).
            return wordPartsReader.now
        case .rtfd:
            // A rich text package is read as rich text is (below), and from
            // "1.4.0" its attachments too: a picture as a picture, and any
            // other file named at its place (DR17). Only these books are read
            // again for it. "1.5.0" is for rich text's "1.4.0".
            return "1.5.1"
        case .rtf:
            // TextMouth's own reader reads rich text (FMT47) instead of
            // textutil: headings from the style sheet, bold and italic, and
            // pages at every \page, \pagebb, and page-starting \sect, so the
            // books of these two formats are read again once ("1.1.0"). At
            // "1.2.0" text a tracked change deleted or moved away is not
            // read, a list item inside a table cell is a list in the Markdown
            // (the reading text leaves every list's number out), footnotes
            // and endnotes are read after the text, and a shape's text box
            // right after the paragraph that holds it. At "1.3.0" a picture or
            // shape is read as its description (DR35), and a picture without
            // one says so (FR62). At "1.4.0" a link keeps its address, a table
            // is one in the Markdown, as a Word document's is, and a numbered
            // list begins at its own number (FR125). No stored text tells which
            // of them its file has, so every such book is read again once more.
            return "1.4.1"
        case .doc:
            // Word 97-2003 is read by TextMouth's own reader (FMT47) from
            // "1.1.0", which finds the pages and the headings by the
            // document's own structure, so every .doc book is read again once.
            // At "1.2.0" it leaves hidden text out, reads the formatting
            // that a fast-saved document keeps in its pieces, makes Word's own
            // numbered and bulleted paragraphs list items (their numbers are
            // not heard while `WordDocumentReader.speaksListNumbers` is off),
            // and reads the main document's text boxes after the notes, so
            // every .doc book is read again once more. At "1.3.0" it reads
            // Word 6 and Word 95 documents too (which Apple's textutil read before
            // on the Mac): their headings from the style sheet, their hidden
            // text, tracked deletions, numbering and notes by the same
            // policy, and Far East and Cyrillic text in the code page their
            // fonts name, so every .doc book is read again once more. At
            // "1.4.0" a Word 97 picture is read as its description (DR35), or
            // says that it has none (FR62). At "1.4.1" localized automatic
            // Office picture notes are stripped (FU118). At "1.4.2" numbered
            // lists keep their starting numbers, continuations, and letter or
            // Roman styles (B378); only a book whose stored text has a numbered
            // list needs its file again (`changeToldByText(of:)`).
            return "1.4.2"
        case .odt:
            // OpenDocument text (FMT27) is read by TextMouth's own reader from
            // "1.1.0": the document's own headings, the pages of its style
            // breaks, master pages, and soft page breaks, hidden text left
            // out, and notes after the text, so every such book is read again
            // once. At "1.2.0" a picture's description is marked as one, so
            // that the Pictures setting applies to it (B257), and a picture
            // without one says so (FR62), so every such book is read again once
            // more. "1.3.0" is for what rich text's "1.4.0" is. At "1.3.3" the
            // hidden rows and columns of a table are left out (B506), so only a
            // document with one is read again.
            return hiddenCellReaders[format]?.now
        case .wordml:
            // Word 2003 XML (FMT53) is read by TextMouth's own reader from
            // "1.1.0", with the same policy for hidden text and notes. At
            // "1.2.0" a row marked hidden (`w:trPr/w:hidden`) no longer hides
            // the visible words in it, which each run's own toggle decides
            // (the hidden row rule of `DOCXHiding`), so every such book is
            // read again once more. At "1.3.0" a symbol (w:sym) and text
            // typed in a symbol font are read through the tables by font
            // that the Word 97 reader uses, so every such book is read again
            // once more. At "1.4.0" a picture is read as its description
            // (DR35), or says that it has none (FR62), and a table style's
            // symbol font is read as its signs (DR20).
            return "1.4.1"
        case .braille:
            // Braille gained its pages later, each braille page of a BRF or
            // a PEF (PG12), so its own case reads again only braille books
            // (V07). A BRL, which has no pages, shares the format: it is read
            // again once, as every braille book from before pages is, and
            // then stamped. At "1.1.0" the page analyzer drops a running head
            // that repeats on three pages or more (and takes a braille page
            // number at its left), takes a Roman numeral print page change
            // line out of the text, and reads a centered "Chapter" row that
            // runs straight into an indented row as a heading, so every
            // braille book is read again once; a book with none of those
            // reads byte for byte as before. (The braille helper's own
            // fixes, `brfdecode`'s, ride on this bump.) At "1.1.1" a running
            // head that differs only by a part or volume number from the
            // repeating one is left out too ("life of pi. part2" among
            // "part1" pages); 1.1.0 shipped in 0.4.8, so books stamped
            // 1.1.0 are read again once more. At "1.1.2" the longest line a
            // book's width can be measured from leaves out the longest line
            // of each of the longest twentieth of its pages
            // (`BraillePageAnalyzer`'s `longestLine(ofPages:)`, FMT56), so a
            // stray long line no longer widens the page and keeps its
            // centered headings and page numbers from being found; 1.1.1
            // shipped in 0.4.9, so every braille book is read again once
            // more. A book of fewer than 20 pages, or one whose longest line
            // is on more of its pages than that, reads byte for byte as
            // before. At "1.2.0" the page numbers are read where each of the
            // two layouts puts them (B25, `BraillePageAnalyzer.TopLineTally`):
            // a book that numbers its braille pages on line 1 and shows no
            // print page is labelled by those numbers, where its labels were
            // counts; a front matter page's Roman numeral at the end of line
            // 1 is a page number and leaves the text; and a page whose
            // number is left off, as the even pages of a two-sided book's
            // are, takes the number its place gives it
            // (`BraillePageNumbers.fillImpliedLabels(in:)`). 1.1.2 shipped
            // in 0.5.11, so every braille book is read again once more. A
            // book that ends every page with its braille page number, and
            // has no Roman numeral at the end of a first line, reads byte
            // for byte as before. At "1.3.0" a word divided at the end of
            // a braille line is one word again where the book has it
            // elsewhere (DR07), a list's items are items and not paragraphs
            // (DR08), EBAE's numbers keep their digits and marks (B147) and its
            // web addresses their signs (B220), the letters and words that
            // liblouis takes for each other in contracted UEB (B202) and EBAE
            // (DR12) read right ("a.m.", "(it)", and "M. Waldman"), and a
            // contracted British book is read with EBAE's table
            // (`BritishBraille`, B155), which changes one word in five of it: of
            // 33,383 places in three novels read both ways, four in five came to
            // their own word, and none was more than 20 words from it. 1.2.0
            // shipped in 0.6.3, so every braille book is read again once more;
            // one with none of these reads byte for byte as before. At "1.4.0"
            // capitals hold over a hyphen and an apostrophe in American
            // braille, "SELF-MADE", stammered and spelled words are read in
            // letters, "w-will" and "s-t-o-p", initials with one capital sign
            // in capitals, "B.B.C.", and "rock 'n' roll", "egg's", "a.m.'s",
            // "(...)", "yes:no", and ".NET" are read right (B219), and so is
            // a bracket in quotation marks in contracted UEB (B226), and a
            // British time, "10:30"; a word divided at a line's end that the
            // book doesn't have whole keeps no space (FU85). In English braille
            // a word or number divided by a line-continuation sign is whole,
            // and a contents page is a list without its guide dots; and in any
            // braille a paragraph set in from the left is one, where each row
            // was a paragraph or a heading (FU88). In UEB the letters of a
            // passage in capitals are capitals, passages in grade 1 and of
            // numbers, raised and lowered numbers, ".375", joined letters, and
            // the quotation marks of two cells are read, and in American
            // braille "George V", "beefsteak", "girlfriend", a quotation after
            // a hyphen, a question mark after a dash, and "2 1/2" for a mixed
            // number, which had a hyphen in it (FU99). Uncontracted British
            // braille is read as contracted is, and British web addresses
            // by their own computer code. 1.3.0 shipped
            // in 0.6.11, so every braille book is read again once more; one
            // with none of these reads byte for byte as before. At "1.5.0"
            // raised and lowered numbers are read in British braille, "m²"
            // and "H₂O", and those of several signs in UEB, "s⁻¹" (B276);
            // British braille's signs of arithmetic, which came as the
            // names of their dots, its words beside a slash, "in/out", and
            // in contracted American and British braille longer words with
            // a shortform, "armchair" and "aftermath", a word between
            // asterisks or underscores, "a and/or b", and "Ch. 5" (B277,
            // B282); repeated paragraph openings stay, a number of two
            // pages, "44-45", and a sequence of Roman numerals can name
            // print pages, and a line of dots 3-6 in a paginated book can
            // start a page without a number (PG15). American braille's
            // closing italic sign is known before letters, and its
            // combined bold italic (DR10); and in American and British
            // braille the hyphen of "-John" isn't "com" (B324).
            // 1.4.0 shipped in 0.6.13, so every braille book is read
            // again once more; one with none of these reads byte for byte
            // as before. At "1.5.1" a contracted Hungarian book reads
            // "kicsi" instead of "kicsakis" and "nincs" instead of
            // "ninemcsak" (B317), and a contracted American or British one
            // "vitamin C--that" instead of "vitamin C--t" and "Fr-Frieda"
            // instead of "Friend-Frieda" (B338). 1.5.0 shipped in 0.6.14,
            // and only a book in one of these three tables is read again
            // for this (`tablesReadBetter`). At "1.6.0" both names of
            // a braille page are kept. A text without page markers needs
            // no new names (`changeToldByText(of:)`, FR68). At "1.6.1" a
            // blank row at a page's foot doesn't cut a sentence, and a PEF
            // whose lines end before its page does keeps its page numbers
            // out of the text; in contracted UEB a mark before a note's
            // sign, a bracket or a number is no letters, "home,*", and in
            // uncontracted UEB a quotation can begin after a dash. 1.6.1
            // shipped in 0.6.21. At "1.6.2" the paper's left margin is no
            // indent, which made a paragraph of each row; a mark before any
            // other sign is no letters, nor one in contracted American and
            // British braille, where "Omaha." was "Omahadd"; and six-dot
            // Italian reads "così" and "disse" as written. A stored text
            // tells all of these by itself but a PEF's page numbers and
            // the Italian words.
            return "1.6.2"
        case .markdown:
            // The first stamp distinguishes saved places that counted
            // footnote marks. Only the reading of content.md changes (FMT66).
            return "1.0.0"
        case .txt:
            // Plain text's form feeds begin pages (PG13), and its own case
            // reads again only plain text books (V07). Most hold no form
            // feed between words: each is read again once, its content.md
            // byte for byte as before, and then stamped. At "1.0.1" the
            // decoder recognizes UTF-16 in an alphabet and in Chinese,
            // Japanese, and Korean, and UTF-32, written without a
            // byte-order mark (`TextFileDecoder.unmarkedUnicode(in:)`), so a
            // book of such a file, read before as UTF-8 with control
            // characters in it (Cyrillic UTF-16 is valid UTF-8) or as
            // Windows-1252, is read again once, and every other plain text
            // book a second time, byte for byte as before.
            // At "1.1.0" a short line is a heading only where
            // most of its letters are capitals, so a text in Chinese, Arabic,
            // or another script without any no longer has one at nearly every
            // line; a line that an ideographic space indents, or of Japanese
            // speech, begins a paragraph (B198); and so does every line of a
            // text with a paragraph on each (B210). Every plain text book is
            // read again once more, one without such lines byte for byte as
            // before. At 1.1.1 the chapter numbers of Chinese, Japanese
            // and Korean books give them headings (FU96). Only a text
            // holding one of these lines needs a new reading.
            return "1.1.1"
        case .mobi:
            // A Kindle book of the MOBI family has pages when it is in KF8
            // (FMT48): that format keeps the page-break elements of the EPUB
            // it was made from, and they are read as pages. A MOBI 6 book
            // has pages only with a page file. A hybrid file is read from its KF8 half from
            // "1.0.0", which keeps the headings at the levels the author gave
            // them, so every .mobi book is read again once. At "1.1.0" a soft
            // hyphen is left out of a MOBI 6 book's words and contents too (a
            // KF8 book's already were; a soft hyphen hid a word from search, was
            // a hyphen in braille, and a pause in speech), a KF8 book's pieces
            // that calibre cut are joined into chapters by a rule that gives
            // an essay after a header its own chapter and a licence's opening
            // words their licence's chapter, so every .mobi book (.azw3
            // included) is read again once more. At "1.1.1" a page from a
            // page file (.apnx) no longer changes the words around it: its
            // place in the markup moves to its word's start (each Chinese or
            // Japanese character a word of its own), never inside a tag, a
            // character, or a character reference; a page before a
            // document's first words or after its last is kept; and a page
            // where calibre cut a paragraph in two leaves it whole. A
            // KF8 book's generated contents is found before any anchor goes
            // in, so a page inside one of its links no longer has it read
            // aloud (B73). At "1.1.2" a page from a page file begins at its
            // word in Chinese, Japanese, and Thai too, by the rule every
            // place shares (`String.wordRange(at:within:)`): at "1.1.1" it
            // could begin inside a word, or at its phrase (B81). Every .mobi
            // book is read again once more. At "1.1.3" a picture alone in a
            // table cell stays in the text (B171), and at "1.1.4" one above
            // its caption leaves its row whole (B195). At
            // "1.1.4" too a page from a page file after a space written as a
            // reference (`&nbsp;`) begins at its own word, and the second of
            // two pages in one run without spaces is kept (B82), and a picture
            // without a description says so (FR62). Since "1.1.2" a book without
            // a page file, and without tables read with commas, is asked by its
            // text whether it reads otherwise (`changeToldByText(of:)`).
            return quietReaders[format]?.now
        case .kfx:
            // A KFX book (FMT52) has pages when it carries a print page
            // list; one named APPROXIMATE_PAGE_LIST is a machine's guess and
            // is not read as pages. The format has its own case and version.
            return equationReaders[format]?.now
        case .picture, .comic:
            // Pictures of pages (FMT34) have their pages from their first
            // reading: each picture, each page of a TIFF, and each picture of
            // a comic book archive is a page of the book. At "1.1.0" lines
            // whose letters touch, and small print, which text recognition
            // lost without a word, are read (B56, `LostRows`), and a comic's
            // page has its words in the story's order (DR14, `ComicPage`), so
            // every such book is read again once. A scanned PDF gains the lines
            // too, when its listener says so (FU98). Print in another script
            // than the Latin is read since B224, which raised no version: a
            // book in one was refused as having no text, an English one reads
            // as it did, and Redo Text Extraction gives a foreign line it quotes.
            return "1.1.0"
        case .slides:
            // A slide deck (FMT33, FMT36) has its pages from its first
            // reading: each slide that is shown is a page, labelled with its
            // number in the deck (`SlideBookWriter`). Raise this when either
            // slide reader or the writer changes what a deck's book holds.
            // At "1.1.0" a slide's heading says its number before its title
            // (FR63, `SlideWording.heading(number:title:)`), and a deck that
            // begins at another number is numbered from it, so every such
            // book is read again once. A picture's description is marked as
            // one there too, so that the Pictures setting applies (B257), and a
            // picture without one says so (FR62). A PowerPoint
            // paragraph's bullet or number is its file's too (FU17).
            // At "1.1.1" an automatic number in a PowerPoint 2000 file
            // replaces its old bullet, and the XML format can give its
            // numbered lists letters or Roman numerals (FU127).
            return equationReaders[format]?.now
        case .iworkKeynote:
            // A Keynote presentation's pages are its slides, from its first
            // reading. At "1.1.0" it is written as every slide deck is, its
            // notes after "Speaker notes:" (FU16), its headings saying their
            // slides' numbers, and its pictures marked as pictures (B258), or
            // as ones without a description (FR62).
            // Like the other iWork files, its tables use the region's digits at 1.1.1.
            return "1.1.1"
        case .iworkPages, .iworkNumbers:
            // Neither app's file keeps pages, so these write no page
            // markers; a version is how their books are read again when what
            // the reader makes of them changes. At "1.1.0" a picture is
            // marked as one, so that the Pictures setting applies (B258), or as
            // one without a description (FR62), and
            // a Numbers number, currency, or percentage is written as the
            // other spreadsheet readers write it (FU16). Nothing in a stored
            // text tells whether either would change it, so each is read once.
            // At 1.1.1 the shared writer uses Arabic and Persian digits too (FU127).
            return "1.1.1"
        case .spreadsheet:
            // A sheet has no pages either. At "1.1.0" a number of sixteen
            // digits or more, which was read as an exponent, and a decimal of
            // more than ten have every digit (FU16).
            // At 1.1.1 the shared writer uses Arabic and Persian digits too (FU127).
            // At 1.1.2 the OpenDocument reader skips hidden groups (B456).
            // Only a sheet with such a group needs its cells read again.
            return hiddenCellReaders[format]?.now
        default:
            return nil
        }
    }

    /// FR83 adds the equation's reading and MathML. The old text alone
    /// gives no clue where an equation used to be. Once only, look in
    /// the source. A book without a formula just takes the new stamp.
    private static let equationReaders: [BookFormat: (before: String, now: String)] = [
        .epub: ("1.0.6", "1.0.7"), .html: ("1.0.8", "1.0.9"), .daisy: ("1.0.5", "1.0.6"),
        .docx: ("1.6.1", "1.6.2"), .odt: ("1.3.1", "1.3.2"), .slides: ("1.1.1", "1.1.2"),
        .kfx: ("1.0.0", "1.0.1"), .mobi: ("1.1.5", "1.1.6"),
    ]

    /// Only the source can say whether text came from a differently named
    /// part in Word, or from a hidden row or column in OpenDocument: one in a
    /// hidden group of a spreadsheet (B456), any in a text document (B506).
    private static let wordPartsReader = (before: "1.6.2", now: "1.6.3")
    private static let hiddenCellReaders: [BookFormat: (before: String, now: String)] = [
        .spreadsheet: ("1.1.1", "1.1.2"), .odt: ("1.3.2", "1.3.3"),
    ]

    /// The page readers since they leave out ruby's notes and the words in
    /// place of a film, a recording or a script (FU148). EPUB's also reads a
    /// picture's text alternative (B482). Once only, look in the file: a book
    /// with neither takes the new stamp.
    private static let quietReaders: [BookFormat: (before: String, now: String)] = [
        .epub: ("1.0.7", "1.0.8"), .html: ("1.0.9", "1.0.10"), .mobi: ("1.1.6", "1.1.7"), .daisy: ("1.0.6", "1.0.7"),
    ]

    /// The page readers that only keep a picture alone in its table cell
    /// (B171), each with the version before it. Only the text of a table read
    /// with commas (B26) differs, with names before its cells too (FR25), so
    /// for a book that records no such table the older version is as good as the newer one
    /// (`reader(named:format:tables:brailleTable:)`).
    private static let cellPictureReaders: [BookFormat: (before: String, now: String)] = [
        .epub: ("1.0.3", "1.0.4"), .html: ("1.0.5", "1.0.6"), .mobi: ("1.1.2", "1.1.3"),
    ]

    /// The braille page reader that reads only the books in some tables
    /// (`tablesReadBetter`) better than the one before it. To a book in any
    /// other table the older version is as good as the newer one
    /// (`reader(named:format:tables:brailleTable:)`).
    private static let brailleTableReader = (before: "1.5.0", now: "1.5.1")

    /// The file names, the same in TextMouth and on the Mac, of the braille
    /// tables whose books `brailleTableReader` reads better: contracted
    /// American, contracted British, which is read with American's table
    /// (B338), and contracted Hungarian (B317). Not a table that only writes
    /// other braille than before.
    private static let tablesReadBetter: Set<String> = ["en_US.tbl", "en_GB.tbl", "hu-hu-g2.ctb"]

    /// 1.1.1 changes printed lines alone. Text recognition still has the
    /// same offer and the same retry count as it had under 1.1.0.
    private static let printedPDF = (before: "1.1.0", now: "1.1.1")

    /// Only the successful previous reader is due for this comparison.
    /// Missing pages and an outstanding retry have their own paths.
    static func checksPrintedPDF(_ book: Book) -> Bool {
        book.format == .pdf && book.pageReaderVersion == printedPDF.before
    }

    /// The page readers that read the books of the one before them better,
    /// but only when the listener says so (FU98): reading a scan again takes
    /// minutes, and its text stands until then. The launch takes the older
    /// one for the newer (`reader(named:format:tables:brailleTable:)`).
    private static let offeredReaders: [BookFormat: (before: String, now: String)] = [.pdf: ("1.0.0", printedPDF.now)]

    /// Whether `book` was read by the older reader of `offeredReaders`, so
    /// that its listener may be asked whether to read it again. Not one that
    /// the next launch reads again by itself.
    static func offersBetterReading(of book: Book) -> Bool {
        guard let reader = offeredReaders[book.format], let stamp = book.pageReaderVersion, !isTriedAgain(stamp) else { return false }
        #if os(iOS)
        #if DEBUG
        // An interface test's scan was imported just now.
        if PhoneLaunchRequest.scanText(ProcessInfo.processInfo.environment) != nil { return true }
        #endif
        #endif
        return version(of: stamp) == reader.before
    }

    /// The stamp of `book` once its listener has left the text as it is, or
    /// there is nothing to offer: the reader of now, with the note of an earlier failure.
    static func stampLeavingText(of book: Book) -> String? {
        guard notesFailure(book.pageReaderVersion) else { return current(for: book.format) }
        return failedStamp(for: book.format, keeping: book.pageReaderVersion)
    }

    /// An edit ends the retries, but can't vouch for pages recognition
    /// missed. Other edits keep their usual current stamp (PG16).
    static func stampKeepingEdit(of book: Book) -> String? {
        leavesPagesUnread(book.pageReaderVersion) ? stampLeavingText(of: book) : current(for: book.format)
    }

    /// The page readers whose changes a stored text tells of, each with the
    /// version before it. A text without their marks (`textChanges(_:)`) has
    /// the words the newer reader would give it, so its book is not read
    /// again: only its stamp is raised
    /// (`LibraryViewModel.pageUpgradeCheck(of:access:)`).
    private static let toldByText: [BookFormat: (before: String, now: String)] = [
        .txt: ("1.1.0", "1.1.1"),
        .epub: ("1.0.4", "1.0.6"), .html: ("1.0.6", "1.0.8"), .mobi: ("1.1.3", "1.1.5"), .daisy: ("1.0.2", "1.0.5"),
        .docx: ("1.6.0", "1.6.1"), .doc: ("1.4.1", "1.4.2"), .wordml: ("1.4.0", "1.4.1"),
        .rtf: ("1.4.0", "1.4.1"), .rtfd: ("1.5.0", "1.5.1"), .odt: ("1.3.0", "1.3.1"),
        .slides: ("1.1.0", "1.1.1"),
        .iworkPages: ("1.1.0", "1.1.1"), .iworkKeynote: ("1.1.0", "1.1.1"),
        .iworkNumbers: ("1.1.0", "1.1.1"), .spreadsheet: ("1.1.0", "1.1.1"),
        .braille: ("1.6.1", "1.6.2"),
    ]

    /// These formats write numeric cells with the same formatter.
    private static let sheetReaders: Set<BookFormat> = [.iworkPages, .iworkKeynote, .iworkNumbers, .spreadsheet]

    /// The HTML readers that knew a numbered list's start but not its style.
    private static let decimalReaders: [BookFormat: String] = [
        .epub: "1.0.5", .html: "1.0.7", .mobi: "1.1.4", .daisy: "1.0.3",
    ]

    /// Whether the Word reader of now may write `markdown`, a stored text, in
    /// another way: it holds a link, a table, a numbered item, or a mark whose
    /// words stand on the next line (B344, B345). Only its file tells more
    /// (`LibraryViewModel.pageUpgradeCheck(of:access:)`).
    @Sendable private static func wordTextMayChange(_ markdown: String) -> Bool {
        markdown.range(of: #"(?m)\]\([^<]|^ *(?:\||\d+[.)] |(?:#+|-|\d+[.)])$)"#, options: .regularExpression) != nil
    }

    /// Only the source tells whether a space was a line ending, and
    /// emphasis or link syntax can intervene. Require characters that
    /// could join on both sides of a space in the same saved line (FU96).
    @Sendable private static func mayJoinLines(_ markdown: String) -> Bool {
        guard markdown.containsUTF8Byte(32) else { return false }
        var sawLetter = false, sawSpace = false
        for scalar in markdown.unicodeScalars {
            if scalar == "\n" {
                sawLetter = false
                sawSpace = false
            } else if scalar == " " {
                sawSpace = sawLetter
            } else if WordScript.joinsAcrossLines(scalar) {
                if sawSpace { return true }
                sawLetter = true
            }
        }
        return false
    }

    /// A space the printer added (B365) can look exactly like one the
    /// author typed. Only DAISY 2.02, recognized by its NCC, used that
    /// printer. The launch compares the candidate's bytes to be sure.
    private static func mayHaveSplitWords(_ markdown: String, in file: URL) -> Bool {
        // The previous printer was already off for Chinese and Japanese.
        // A row read alone could therefore lack even its cell separators.
        guard markdown.containsUTF8Byte(32) || markdown.unicodeScalars.contains(where: WordScript.joinsAcrossLines) else { return false }
        // A file that is gone, damaged or on a volume that is away can't
        // say. The normal read says why, and whether to try again.
        guard let package = try? DAISYParser.makeFileProvider(from: file) else { return true }
        return DAISYParser.nccPath(in: package.listFiles()) != nil
    }

    /// Whether a document in `file`, an EPUB or a DAISY 2.02 book, gives a
    /// numbered list letters or Roman numerals (FU127), which a text stored
    /// before doesn't tell. Few do, and looking takes far less time than
    /// reading the book again. Each is decoded as its reader decodes it, and
    /// may have its names in capitals. True of a file that is no such package:
    /// a web page is read again as quickly, and a Kindle book's text is packed.
    private static func mayLetterLists(in file: URL) -> Bool {
        guard let package = try? DAISYParser.makeFileProvider(from: file) else { return true }
        return package.listFiles().contains { path in
            guard ["html", "htm", "xhtml", "xht", "xml"].contains((path as NSString).pathExtension.lowercased()),
                  let document = try? package.readFile(at: path) else { return false }
            return TextFileDecoder.markupText(document)
                .range(of: #"(?i)<ol\b[^>]*\btype\s*=\s*["']?[ai]\b"#, options: .regularExpression) != nil
        }
    }

    /// Whether the other readers of `toldByText` would give `markdown`, a
    /// stored text, other words or numbers than it has:
    /// - a picture without words, or with its file's name for a description,
    ///   gets a note unless it is decoration (FR62, FU116);
    /// - a row is whole at a picture above its caption (B195);
    /// - a numbered list, which was always numbered from 1, may begin
    ///   elsewhere in the book (FU113), which only the book's file tells.
    @Sendable private static func textChanges(_ markdown: String) -> Bool {
        PictureMarkdown.mayLackNotes(markdown) || TableRowMarkdown.hasRowEndingAtPicture(in: markdown)
            || MarkdownMarkerWriter.hasNumberedList(in: markdown) || mayJoinLines(markdown)
    }

    /// Both readings of the same content.md, only when they differ. The
    /// launch uses them to move places without writing over the text.
    typealias MarkdownNoteChange = @Sendable (String) -> (before: DocumentContent, after: DocumentContent)?

    /// The comparison for a Markdown book from before footnotes (FMT66).
    /// Code and literal examples can look like notes. Compare the actual
    /// words, which also finds short definitions once lost as link targets.
    static func markdownNoteChange(of book: Book) -> MarkdownNoteChange? {
        guard book.format == .markdown, book.pageReaderVersion == nil, current(for: .markdown) == "1.0.0" else { return nil }
        let title = book.title, author = book.author
        return { text in
            guard MarkdownFootnotes.mayHaveDefinition(text) else { return nil }
            let before = ContentMarkdown.parseMultiChapterMarkdown(text, bookTitle: title, bookAuthor: author, readsFootnotes: false)
            let after = ContentMarkdown.parseMultiChapterMarkdown(text, bookTitle: title, bookAuthor: author)
            guard before.chapters.map(\.text) != after.chapters.map(\.text) else { return nil }
            return (before, after)
        }
    }

    /// Whether the page reader of now would give a stored text other words,
    /// asked of the text itself, and of the file where the text can't tell
    /// (`mayLetterLists(in:)`), for a `book` that is behind it in such a
    /// change alone (`toldByText`); nil for any other book, which is read
    /// again. A Kindle book is one of those when its package holds a page file.
    static func changeToldByText(of book: Book) -> (@Sendable (String) -> Bool)? {
        if let change = markdownNoteChange(of: book) { return { change($0) != nil } }
        guard let stamp = book.pageReaderVersion, !stamp.contains(noteSeparator) else { return nil }
        return change(of: book, stamp: stamp, through: current(for: book.format))
    }

    /// The same for the updates up to `version`. The last ones ask the
    /// book's file, each after the questions of those before it.
    private static func change(of book: Book, stamp: String, through version: String?) -> (@Sendable (String) -> Bool)? {
        // Capture the path, not the book. Do not open the source if an
        // earlier change already calls for a new reading.
        let file = book.bookFileURL, format = book.format
        let before: String, isInFile: @Sendable () -> Bool
        if let step = quietReaders[format], version == step.now {
            before = step.before
            isInFile = {
                (format == .epub && (try? EPUBParser.textAlternatives(ofBookAt: file))?.isEmpty == false)
                    || EquationSource.silencedLetters(in: file, format: format) != nil
            }
        } else if let step = equationReaders[format], version == step.now {
            before = step.before
            isInFile = { EquationSource.contains(in: file, format: format) }
        } else if format == .docx, version == wordPartsReader.now {
            before = wordPartsReader.before
            isInFile = { DOCXParser.usesRenamedParts(at: file) }
        } else if let step = hiddenCellReaders[format], version == step.now {
            before = step.before
            isInFile = { format == .odt ? ODTDocumentReader.hidesTableParts(at: file) : SpreadsheetReader.hasHiddenGroups(in: file) }
        } else {
            return earlierChange(of: book, stamp: stamp, through: version)
        }
        let earlier = change(of: book, stamp: stamp, through: before)
        guard reader(named: stamp, of: book) == before || earlier != nil else { return nil }
        return { earlier?($0) == true || isInFile() }
    }

    /// How many letters the reader of now may take from `markdown`, `book`'s
    /// stored text: those of the words it has stopped reading (FU148). Nil
    /// where an earlier update calls for a new reading, or nothing does.
    static func lettersToLose(of book: Book, from markdown: String) -> Int? {
        guard let stamp = book.pageReaderVersion, let step = quietReaders[book.format],
              change(of: book, stamp: stamp, through: step.before)?(markdown) != true else { return nil }
        return EquationSource.silencedLetters(in: book.bookFileURL, format: book.format)
    }

    /// A book may have missed more than one update. Ask the previous
    /// reader's question up to the version reached before equations.
    private static func earlierChange(of book: Book, stamp: String, through version: String?) -> (@Sendable (String) -> Bool)? {
        guard let reader = toldByText[book.format], version == reader.now else { return nil }
        // Only 1.0.5 shipped with the first article finder. Its text
        // cannot say which nodes were dropped, or whether the page was
        // too costly to search. Check before treating it as 1.0.6 on
        // the strength of the table setting alone (FU36).
        if book.format == .html, stamp == "1.0.5", book.htmlArticleRequest != nil { return nil }
        let previous = self.reader(named: stamp, of: book)
        let wasDecimal = previous == decimalReaders[book.format]
        let isDAISY = book.format == .daisy
        if wasDecimal || (isDAISY && (previous == "1.0.4" || previous == reader.before)) {
            let file = book.bookFileURL
            return { markdown in
                // An update may skip one or both of the earlier changes.
                if previous == reader.before, textChanges(markdown) { return true }
                // A page or a mark beside a tag can leave a space in
                // Chinese or Japanese in either kind of DAISY book.
                if mayJoinLines(markdown) { return true }
                if wasDecimal, MarkdownMarkerWriter.hasNumberedList(in: markdown, anyStart: true),
                   mayLetterLists(in: file) { return true }
                return isDAISY && mayHaveSplitWords(markdown, in: file)
            }
        }
        if book.format == .docx, previous == "1.5.0" {
            return { wordTextMayChange($0) || PictureMarkdown.hasLocalizedOfficeNote(in: $0) }
        }
        if book.format == .doc, previous == "1.4.0" {
            return { PictureMarkdown.hasLocalizedOfficeNote(in: $0) || MarkdownMarkerWriter.hasNumberedList(in: $0) }
        }
        // A BRL has no pages, and eBraille says itself where its pages and
        // paragraphs begin. Of any other, 1.5.1 kept no print names.
        if book.format == .braille, ["1.5.1", "1.6.0", reader.before].contains(previous) {
            // Hardly an Italian book is without "così" or "disse".
            if let table = book.brailleTable, BrailleTableSource.parse(table).fileName == "it-it-comp6.utb" { return nil }
            let file = book.bookFileURL
            var signs = [
                // A mark before a note's sign as letters or a digit, "homeea*" for "home,*" and "home8*" for "home?*", or "t[2]" for "that[2]".
                #"[\p{L}\p{N}]\\[\[*]"#,
                // One before another sign, "(oz)dis²" for "(oz).²" and "homeea$5" for "home,$5".
                #"(?:ea|bb|cc|dd|ff|gg|[)\]}](?:dis|be|con))[\\"”'’)]*(?:\\\*|[\[({†‡§¶\p{N}$£€&#@<>%+=~°])"#,
                // "Omahadd" for "Omaha.", "But+" for "B+", and "—?But" for "—"But".
                #"hadd(?!\p{L})|\p{L}{2}\\[+%]|[-—](?:\\\()?\\\?[\p{L}\p{N}]"#,
                // Every row beside a left margin as a paragraph: three in a row that stop within a sentence.
                #"(?:[\p{Ll},]\n\n\p{Ll}[^\n]*){3}"#,
            ]
            if previous != reader.before, !BrailleBookReader.isEBrailleSource(file) {
                // Nor does a PEF's text say whether a number in it was a page's. In any other a page
                // begins a paragraph after one that stops within a sentence.
                let isAnyPage = previous == "1.5.1" || file.pathExtension.lowercased() == "pef"
                signs.append((isAnyPage ? "" : #"[^\s.!?:"”]\n\n"#) + MarkdownPageMarker.prefix)
            }
            return { [signs] text in signs.contains { text.range(of: $0, options: .regularExpression) != nil } }
        }
        guard previous == reader.before else { return nil }
        if book.format == .txt { return PlainTextParser.hasNumberedChapter }
        // A table row is an ordinary paragraph. Slide and sheet headings
        // can have numbers too, but they never come from cells.
        if sheetReaders.contains(book.format) {
            let changesDigits = SheetCellFormatter.localDigits() != nil
            let hasPictures = book.format != .spreadsheet
            return {
                (changesDigits && $0.range(of: #"(?m)^(?!#|<!--)[^\r\n0-9]*[0-9]"#, options: .regularExpression) != nil)
                    || (hasPictures && PictureMarkdown.hasLocalizedOfficeNote(in: $0))
            }
        }
        // Where a page file's pages begin has changed too (B82), and no text tells.
        if book.format == .mobi, KindlePageFile.companion(of: book.bookFileURL) != nil { return nil }
        // PowerPoint 2000's numbers used to be bullets. Its XML successor
        // wrote decimal numbers for all schemes, including letters.
        if book.format == .slides {
            switch book.bookFileURL.pathExtension.lowercased() {
            case "ppt", "pps", "pot":
                return { $0.range(of: #"(?m)^ *- "#, options: .regularExpression) != nil || PictureMarkdown.hasLocalizedOfficeNote(in: $0) }
            case "odp", "otp", "fodp": return PictureMarkdown.hasLocalizedOfficeNote
            default:
                return { MarkdownMarkerWriter.hasNumberedList(in: $0, anyStart: true) || PictureMarkdown.hasLocalizedOfficeNote(in: $0) }
            }
        }
        switch book.format {
        case .doc: return { MarkdownMarkerWriter.hasNumberedList(in: $0) }
        case .docx, .wordml, .rtf, .rtfd, .odt: return PictureMarkdown.hasLocalizedOfficeNote
        default: return textChanges
        }
    }

    /// The page reader that `stamp` names, without the note of a failure, for
    /// a book of `format` that records `tables` as its table reading
    /// (`Book.tableReading`) and `brailleTable` as its braille table
    /// (`Book.brailleTable`): the one of `cellPictureReaders` when the
    /// stamp names the one before it and the book has no tables read with
    /// commas, `brailleTableReader` when the book is in none of
    /// `tablesReadBetter`, and the one of `offeredReaders` likewise.
    private static func reader(named stamp: String, format: BookFormat, tables: TableReading?, brailleTable: String?) -> String {
        let version = version(of: stamp)
        // A change to printed lines gives a failed scan no new try.
        if format == .pdf, version == printedPDF.before, notesFailure(stamp) { return printedPDF.now }
        // A spreadsheet has no pictures. Where the region keeps Latin
        // digits its two readers agree without asking the stored text.
        if version == "1.1.0", format == .spreadsheet, SheetCellFormatter.localDigits() == nil { return "1.1.1" }
        let isReadBetter = brailleTable.map { tablesReadBetter.contains(BrailleTableSource.parse($0).fileName) } ?? false
        let unchanged: (before: String, now: String)? = format == .braille
            ? (isReadBetter ? nil : brailleTableReader)
            : (tables == nil ? cellPictureReaders[format] : nil)
        guard let reader = offeredReaders[format] ?? unchanged, reader.before == version else { return version }
        return reader.now
    }

    /// `reader(named:format:tables:brailleTable:)` for `book`.
    private static func reader(named stamp: String, of book: Book) -> String {
        reader(named: stamp, format: book.format, tables: book.tableReading, brailleTable: book.brailleTable)
    }

    /// The version `stamp` begins with, without its note.
    private static func version(of stamp: String) -> String {
        String(stamp.prefix { $0 != noteSeparator })
    }

    /// Whether a book of `format` that recorded `stored` as its page reader
    /// (nil when it recorded none), `tables` as its table reading and
    /// `brailleTable` as its braille table is behind the format's current one.
    /// False for a format without pages: such a book is never read again for them.
    ///
    /// A stamp's failure note is not part of its version (`stamp(for:pageRunFailed:previous:)`):
    /// "1.0.0+failed" is page reader 1.0.0, which tried and is not tried
    /// again, while "1.0.0+failed-once" and "1.0.0+pages-unread" are behind,
    /// so that the book is read once more, unless a newer TextMouth on another
    /// Mac wrote it (FR02).
    static func isOutdated(format: BookFormat, stored: String?, tables: TableReading?, brailleTable: String? = nil) -> Bool {
        guard let current = current(for: format) else { return false }
        guard let stored else { return true }
        let version = reader(named: stored, format: format, tables: tables, brailleTable: brailleTable)
        if isTriedAgain(stored) {
            // Tried once more by this reader or a newer one, never an older.
            return !SemanticVersion.isOutdated(stored: current, current: version)
        }
        return SemanticVersion.isOutdated(stored: version, current: current)
    }

    // MARK: - A Page Run That Failed (PG16)

    /// What begins a stamp's note, after its version.
    private static let noteSeparator: Character = "+"

    /// The note of a page run that failed once: the book is read again for
    /// its pages at the next launch.
    private static let failedOnceNote = "+failed-once"

    /// The note of a book some of whose pages text recognition has not read,
    /// because it stopped (B252): they are read at the next launch, and the
    /// reader says so meanwhile (`leavesPagesUnread(_:)`).
    private static let pagesUnreadNote = "+pages-unread"

    /// The text still lacks pages, but another launch won't read them (FU112).
    private static let keptUnreadNote = "+unread-kept"

    /// The note of a page run that failed again, or of a book whose file
    /// could not be read for its pages at all: it is not read again for
    /// them until its format's page reader changes, or Redo Text Extraction
    /// reads it.
    private static let failedNote = "+failed"

    /// The page reader a generation records for a book of `format` whose
    /// stamp was `previous` (PG16): the format's current one when its pages
    /// were read, nil for a format without pages. When the run that reads
    /// them failed or was stopped (`pageRunFailed`),
    /// the book was read without pages, and the stamp notes it rather than
    /// record its pages as done: "1.0.0+failed-once" the first time, which
    /// the next launch reads again, and "1.0.0+failed" when that try fails
    /// too, so a document that always fails is not read at every launch. So
    /// it is with a book of pictures or a PDF, a page of which keeps its earlier
    /// text because it was read clearly worse this time (B56, B225).
    ///
    /// Text recognition that stopped (`stop`, B252) is no fault of the book's,
    /// so it never ends the trying; but when words were read after it, the
    /// fault may be a page's own, and a second failure ends it as ever.
    /// - Parameter leavesPagesUnread: Whether the new text still lacks
    ///   words from a page where recognition could not run.
    static func stamp(
        for format: BookFormat, pageRunFailed: Bool, previous: String?,
        stop: TextRecognitionStop? = nil, leavesPagesUnread: Bool = false
    ) -> String? {
        // A page error on the retry can leave the same gap even though
        // recognition itself now works. Keep the warning until a full read.
        if stop == nil, leavesPagesUnread, Self.leavesPagesUnread(previous) {
            return failedStamp(for: format, keeping: previous)
        }
        guard pageRunFailed, let current = current(for: format) else { return current(for: format) }
        // Carry the outstanding try across a print-only PDF change.
        let isLastTry = previous == current + failedOnceNote || previous == current + pagesUnreadNote
            || (format == .pdf && previous.map { version(of: $0) } == printedPDF.before && isTriedAgain(previous))
        let unread = stop != nil && leavesPagesUnread
        if isLastTry, stop?.worksAgain != false { return current + (unread ? keptUnreadNote : failedNote) }
        return current + (unread ? pagesUnreadNote : failedOnceNote)
    }

    /// Whether `stamp` notes a failure after which the book is read once more.
    private static func isTriedAgain(_ stamp: String?) -> Bool {
        stamp?.hasSuffix(failedOnceNote) == true || stamp?.hasSuffix(pagesUnreadNote) == true
    }

    /// Whether `stamp` says that text recognition stopped before it had read
    /// every page of the book, even when automatic retries have ended.
    static func leavesPagesUnread(_ stamp: String?) -> Bool {
        stamp?.hasSuffix(pagesUnreadNote) == true || stamp?.hasSuffix(keptUnreadNote) == true
    }

    /// The stamp of a book of `format` whose file could not be read for its
    /// pages at all, being gone, or refused as it is (PG16, B79,
    /// `RereadFailure`): the current version, noting a failure that is not
    /// tried again. Keep a warning about the very text still on disk.
    static func failedStamp(for format: BookFormat, keeping stamp: String? = nil) -> String? {
        current(for: format).map { $0 + (leavesPagesUnread(stamp) ? keptUnreadNote : failedNote) }
    }

    /// A refused source must be checked for a new date even when only the cache format rose.
    /// Keep a newer reader's version, and leave an older one alone when the launch switch is off.
    /// With no page reader the note stands alone until the source or cache version changes.
    static func refusalStamp(for book: Book) -> String? {
        guard let version = current(for: book.format) else { return failedNote }
        let stamp = book.pageReaderVersion
        let isCurrent = notesSuccess(stamp)
            && stamp.map { reader(named: $0, of: book) } == version
        return isCurrent || isDueForPages(book) ? failedStamp(for: book.format, keeping: stamp) : stamp
    }

    /// Whether `stamp` notes a failure (`stamp(for:pageRunFailed:previous:)`).
    static func notesFailure(_ stamp: String?) -> Bool {
        stamp?.contains(noteSeparator) ?? false
    }

    /// Whether `stamp` names a page reader that read the book's pages (V05):
    /// it is set, and notes no failure. That reader wrote the book's
    /// content.md, so a build that records every edit Edit Text takes did
    /// (B12), and the launch re-read reads the book again without comparing
    /// its text with its file's, unless content.md changed since its record
    /// (`LibraryViewModel.pageUpgradeCheck(of:access:)`).
    ///
    /// Not so for a book with no stamp, whose text is from before pages, nor
    /// for one whose stamp notes a failure: "+failed" is also written for a
    /// book whose file was missing or no longer extracted, whose content.md
    /// is still its old text. Both are compared. A stamp lost in a round trip
    /// through an older TextMouth sends its book through the compare too,
    /// which is safe.
    static func notesSuccess(_ stamp: String?) -> Bool {
        stamp != nil && !notesFailure(stamp)
    }

    /// Whether the content.md of `book` is certainly TextMouth's own while its
    /// record describes it, so that the launch re-read needs no compare: a
    /// page reader that read its pages wrote it (V05), or text recognition
    /// did, whose pages a compare would read twice more. Pictures of pages
    /// came after B12, so whatever their stamp notes, and so did sheets and
    /// iWork documents, whose first books have no stamp; a PDF did not, and only
    /// a reading that kept the text of a page (B225), or that recognition
    /// stopped in (B252), notes that it is read once more.
    static func vouchesForText(of book: Book) -> Bool {
        let stamp = book.pageReaderVersion
        switch book.format {
        case .picture, .comic, .spreadsheet, .iworkPages, .iworkNumbers: return true
        case .pdf: return notesSuccess(stamp) || isTriedAgain(stamp)
        default: return notesSuccess(stamp)
        }
    }

    /// The line logged for `title`'s book when its run for pages failed and
    /// `stamp` notes it, with what is known of the `problem`, saying whether
    /// the next launch reads it again.
    static func failedRunLogLine(title: String, problem: String?, stamp: String?) -> String {
        let next = isTriedAgain(stamp)
            ? "It is read again at the next launch."
            : "It keeps the text it has until Redo Text Extraction."
        return "PAGES_RUN_FAILED: \(title): \(problem ?? "Its pages could not be read.") \(next)"
    }

    /// Whether `book`'s content.md predates its format's page reader.
    static func isOutdated(_ book: Book) -> Bool {
        isOutdated(format: book.format, stored: book.pageReaderVersion, tables: book.tableReading, brailleTable: book.brailleTable)
    }

    // MARK: - The Launch Re-read's Switch

    /// Whether the startup batch reads the books already in the library
    /// again to give them their pages (PG09): **on** since PG16.
    ///
    /// A review of PG09 (October 21, 2026) found the re-read unsafe to run
    /// on a library the user has worked on, and kept it off until PG16 made
    /// it safe (`LibraryViewModel.pageUpgradeCheck(of:access:)`):
    /// 1. The whole content.md is compared, byte for byte, with the book's
    ///    file read again without pages, where only the chapters' reading
    ///    text was, so an Edit Text change made before B12 that only turned
    ///    a paragraph into a heading, changed a heading's level, or renamed a
    ///    chapter is found as surely as one that changed words. Nothing tells
    ///    such an edit from an extraction that changed since, so text the
    ///    compare cannot match, which no edit record names, is copied beside
    ///    content.md (`content.md.edited-<UTC time>`, `PAGES_REPLACED_TEXT`)
    ///    before the book is read again with pages.
    /// 2. A book whose differing text could not be copied is kept as it is
    ///    and recorded as edited (`editedText`, B12), so no later automatic
    ///    re-read, such as a cache-format bump, replaces its text either; a
    ///    book with an edit record is kept the same way.
    /// 3. A content.md that is exactly the file read with its pages is taken
    ///    for TextMouth's own, written by a batch that stopped before it
    ///    committed the record (a quit does not wait for the batch): only the
    ///    record is stamped, and the text is never taken for the user's edit.
    /// 7. When the reading of the pages fails or times out, the page
    ///    reader is not recorded as done: the next launch tries once more,
    ///    and a second failure is noted in the stamp
    ///    (`stamp(for:pageRunFailed:previous:)`).
    ///
    /// The compare in 1 is for text from before pages. A book an earlier
    /// page reader wrote, whose stamp notes no failure (`notesSuccess(_:)`)
    /// and whose content.md is as its record describes it, is read again
    /// without it (V05): its text would differ from what a newer reader
    /// writes, and every book of the format would keep a copy.
    ///
    /// A book whose file is missing, or no longer extracts, is stamped and
    /// logged once, and the batch ends with one summary line in the debug
    /// log (`PAGES_UPGRADE_SUMMARY`). Setting this to false turns the
    /// re-read off again: no book is then chosen, compared, or stamped for
    /// its pages, while books imported or read again from their files still
    /// gain theirs, since every generation writes them. Tests switch it with
    /// `_setLaunchRereadForTesting(_:)`.
    static let launchRereadIsOn = true

    /// Whether the startup batch is to read `book` again for its pages
    /// (PG09): its content.md predates its format's page reader, and the
    /// launch re-read is switched on (`launchRereadIsOn`). Every choice the
    /// re-read makes asks this, so while it is off the batch neither chooses
    /// a book for its pages, nor refuses to recover a record for them, nor
    /// compares a book's text with its file's, nor records a page reader for
    /// text it keeps.
    static func isDueForPages(_ book: Book) -> Bool {
        isDueForPages(format: book.format, stored: book.pageReaderVersion, tables: book.tableReading, brailleTable: book.brailleTable)
    }

    /// `isDueForPages(_:)` for a book of `format` whose record holds
    /// `stored` as its page reader (nil when it holds none), `tables` as
    /// its table reading, and `brailleTable` as its braille table.
    static func isDueForPages(format: BookFormat, stored: String?, tables: TableReading?, brailleTable: String?) -> Bool {
        launchRereadRuns.withLock { $0 } && isOutdated(format: format, stored: stored, tables: tables, brailleTable: brailleTable)
    }

    /// Whether the re-read runs now: `launchRereadIsOn` in the app, and what
    /// a test set with `_setLaunchRereadForTesting(_:)`. Held under a lock,
    /// since the batch asks on its worker threads.
    private static let launchRereadRuns = OSAllocatedUnfairLock(initialState: launchRereadIsOn)

    /// Switches the launch re-read on or off for a test, and returns how it
    /// was, for the test to put back. The app never calls it.
    @discardableResult
    static func _setLaunchRereadForTesting(_ isOn: Bool) -> Bool {
        launchRereadRuns.withLock { runs in
            let previous = runs
            runs = isOn
            return previous
        }
    }
}
