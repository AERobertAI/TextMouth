/*
 * TextMouthBrailleLibrary.c: the braille translation of TextMouth, as a
 * library both apps build (FMT21; a library since DR34, November 16, 2026).
 *
 * liblouis is C that reads untrusted braille and text, it has had
 * memory-safety bugs, and it is not thread-safe. On the Mac this file is
 * linked into the braille helper program, TextMouthBraille, whose main.c is a
 * thin main around `tmb_translate_stream`: the app runs the helper under its
 * watchdog (WatchedProcess, with a time limit, a memory limit, an output cap,
 * and Cancel), so a hang or a crash in liblouis costs one run of the helper,
 * never the app or the import. include/TextMouthBrailleLibrary.h is this
 * file's interface.
 *
 * `forward` translates print to braille, and `back` braille to print, in the
 * line protocol that include/TextMouthBrailleProtocol.h defines, the one place
 * the app reads it from too (protocol 2, October 21, 2026). In short: each
 * input begins with the protocol's header line, then holds one record for
 * each paragraph, in the same order as the output's; a record is the
 * paragraph's text on one line and its emphasis codes on the next, one code
 * for each character, or an empty line for none. `forward` writes the
 * emphasis it is given into the braille as the table's indicators, and `back`
 * reports the emphasis it reads from the indicators: EBAE's signs and UEB's
 * terminators it finds itself, before liblouis reads the braille
 * (`read_braille`, October 24, 2026). `forward` carries the classes liblouis
 * reads back exactly (`check_readable`) and adds EBAE signs itself only
 * when the words still read back unchanged. With the American and
 * British tables `forward` puts right what liblouis writes wrongly
 * (`mend_cells`, December 21, 2026). Braille, in and out, is
 * Unicode braille patterns (U+2800 to U+28FF), the blank cell U+2800
 * included; a space is never braille. `back-liblouis`, which only tests ask
 * for, reads as `back` does, but by liblouis alone, without the reading
 * passes, exactly as `back` read before them: the tests compare the passes'
 * words with liblouis's own reading of the same braille.
 *
 * liblouis's own errors go to standard error, which TextMouth discards.
 *
 * This file is TextMouth's own, under TextMouth's MIT License. It only calls
 * liblouis's public API (liblouis.h); no code of liblouis's tools/ folder,
 * which is GPL 3, is used.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>

#include "liblouis.h"
#include "include/TextMouthBrailleLibrary.h"
#include "include/TextMouthBrailleProtocol.h"

/* The most characters one input line may hold, or fewer when the caller
   says so (`tmb_limits.max_record_chars`). TextMouth sends paragraphs of
   about 4,000 characters at most (it splits longer ones at blank cells or
   spaces), so this only bounds a line that something else wrote. */
#define MAX_LINE 1000000

/* The first and last Unicode braille patterns. */
#define BRAILLE_FIRST 0x2800u
#define BRAILLE_LAST 0x28FFu

/* The output room tried first, as a multiple of the input's length, and the
   most it may grow to. Braille to print grows (one cell can be a whole word,
   "the"); print to braille grows less, but a character no table defines
   becomes liblouis's escape for it, several cells long. */
#define FIRST_ROOM 8
#define MOST_ROOM 64

/* The cells of output room that must be left over for a translation to be
   believed (see `translate`): more than the 12 cells of liblouis's '\z0010fffd'. */
#define MIN_SPARE_ROOM 16

/* A braille cell by its dots: the Unicode braille pattern U+2800 plus a bit
   for each dot, dot 1 the lowest, so that CELL(D4 | D6), dots 4 and 6, is ⠨
   (U+2828). */
#define D1 0x01u
#define D2 0x02u
#define D3 0x04u
#define D4 0x08u
#define D5 0x10u
#define D6 0x20u
#define D7 0x40u
#define D8 0x80u
#define CELL(dots) ((widechar)(BRAILLE_FIRST | (dots)))

/* The cells the reading passes look for (`read_ebae`, `read_ueb`), named by
   their dots, with what each is in EBAE and UEB. */
#define CELL_BLANK CELL(0)
#define CELL_2 CELL(D2)                 /* ⠂ comma in EBAE; UEB's word indicator after a prefix */
#define CELL_3 CELL(D3)                 /* ⠄ apostrophe; UEB's terminator after a prefix */
#define CELL_4 CELL(D4)                 /* ⠈ UEB's script prefix */
#define CELL_5 CELL(D5)                 /* ⠐ UEB's fourth transcriber prefix */
#define CELL_6 CELL(D6)                 /* ⠠ capital sign */
#define CELL_34 CELL(D3 | D4)           /* ⠌ after ⠸, EBAE's slash; alone, "st" and a fraction's line */
#define CELL_35 CELL(D3 | D5)           /* ⠔ "in" in contracted EBAE, as in ⠔⠖ "into" */
#define CELL_36 CELL(D3 | D6)           /* ⠤ hyphen; two make EBAE's dash */
#define CELL_23 CELL(D2 | D3)           /* ⠆ "be", as in ⠆⠋ "before" */
#define CELL_25 CELL(D2 | D5)           /* ⠒ colon */
#define CELL_26 CELL(D2 | D6)           /* ⠢ "en" in contracted EBAE */
#define CELL_124 CELL(D1 | D2 | D4)     /* ⠋ the letter f */
#define CELL_134 CELL(D1 | D3 | D4)     /* ⠍ the letter m; after ⠨, liblouis's "µ" */
#define CELL_256 CELL(D2 | D5 | D6)     /* ⠲ EBAE's period, and "dd" inside a word */
#define CELL_56 CELL(D5 | D6)           /* ⠰ the letter sign */
#define CELL_45 CELL(D4 | D5)           /* ⠘ UEB's bold prefix */
#define CELL_46 CELL(D4 | D6)           /* ⠨ EBAE's emphasis sign; UEB's italic prefix */
#define CELL_126 CELL(D1 | D2 | D6)     /* ⠣ the second cell of UEB's opening brackets */
#define CELL_156 CELL(D1 | D5 | D6)     /* ⠱ after ⠸, the end of EBAE's computer braille */
#define CELL_1456 CELL(D1 | D4 | D5 | D6) /* ⠹ "th" in contracted EBAE */
#define CELL_235 CELL(D2 | D3 | D5)     /* ⠖ "to", joined to its word, in contracted EBAE */
#define CELL_236 CELL(D2 | D3 | D6)     /* ⠦ EBAE's opening quotation mark */
#define CELL_345 CELL(D3 | D4 | D5)     /* ⠜ the second cell of UEB's closing brackets */
#define CELL_346 CELL(D3 | D4 | D6)     /* ⠬ after ⠸, the start of EBAE's computer braille; "ing" in contracted UEB */
#define CELL_356 CELL(D3 | D5 | D6)     /* ⠴ "by", joined to its word, in contracted EBAE */
#define CELL_456 CELL(D4 | D5 | D6)     /* ⠸ EBAE's bold prefix; UEB's underline prefix */
#define CELL_2356 CELL(D2 | D3 | D5 | D6) /* ⠶ EBAE's parenthesis; UEB's passage indicator */
#define CELL_3456 CELL(D3 | D4 | D5 | D6) /* ⠼ number sign; in UEB's transcriber prefixes */
/* The cells of contracted braille's wordsigns EBAE writes together (`fix_ebae_cells`). */
#define CELL_AND CELL(D1 | D2 | D3 | D4 | D6)      /* ⠯ "and"; after ⠸, computer braille goes on in the next line */
#define CELL_FOR CELL(D1 | D2 | D3 | D4 | D5 | D6) /* ⠿ "for" */
#define CELL_1246 CELL(D1 | D2 | D4 | D6)          /* ⠫ "ed", and UEB's sign of a shape */
#define CELL_OF CELL(D1 | D2 | D3 | D5 | D6)       /* ⠷ "of" */
#define CELL_THE CELL(D2 | D3 | D4 | D6)           /* ⠮ "the" */
#define CELL_WITH CELL(D2 | D3 | D4 | D5 | D6)     /* ⠾ "with" */
#define CELL_A CELL(D1)                            /* ⠁ "a" */
#define CELL_ESCAPE CELL(D1 | D2 | D5 | D6 | D7)   /* ⡳ the backslash of a character's code, which the files hold as ⠳ */

/*
 * TextMouth's own cells have dots 7 and 8, which six-dot braille never has, or dot 8
 * alone, in computer braille (`write_computer_braille`).
 * The app's rewriting of British braille (`BritishBraille`, B155) begins and
 * ends italics with two of them, anywhere in a word, since EBAE's sign ⠨ may
 * be liblouis's full stop (`strip_ebae_word`), and has others for the signs that
 * EBAE lacks, by the name each has in CELL_SIGNS: × as "x", ÷ "d", + "p",
 * = "q", and − "m" (OWN_CELLS), the gap, " ", and "r" and "w" before raised and lowered figures.
 */
#define OWN_DOTS (D7 | D8)
#define ITALIC_BEGINS CELL(D4 | D5 | D6 | OWN_DOTS) /* ⣸ */
#define ITALIC_ENDS CELL(D3 | OWN_DOTS)             /* ⣄ */
#define APP_CELLS "_' xdpqmrw"
#define RAISES CELL(D1 | D2 | D3 | D5 | OWN_DOTS)
#define LOWERS CELL(D2 | D4 | D5 | D6 | OWN_DOTS)
/* ⣐ between two blanks parts two words for liblouis alone: `place_own_cells` takes all three out of the print (`part_signs`). */
#define PARTS_WORDS CELL(D5 | OWN_DOTS)

/* Print's superscripts and subscripts, from ⁰ to ₜ (`LEVELS`). */
#define FIRST_RAISED 0x2070
#define FIRST_LOWERED 0x2080
#define LAST_LOWERED 0x209C

/*
 * The braille codes whose emphasis signs the helper reads itself, before
 * liblouis reads a paragraph back (October 24, 2026; `read_braille`):
 * - EBAE, English Braille American Edition, as BANA writes it (the Library
 *   of Congress's Instruction Manual for Braille Transcribing, fifth
 *   edition, lesson 15): ⠨ before a word, ⠨⠨ before the first word of a
 *   passage of four words or more and ⠨ before its last, and the
 *   termination sign ⠠⠄ where emphasis ends inside a word; bold, where it
 *   is told apart, as ⠸⠨, ⠸⠨⠨, and ⠸⠨ (BANA's Braille Formats, 2011).
 *   liblouis 3.39.0 reads these signs wrongly (`read_ebae`).
 * - UEB, Unified English Braille: after each typeform's prefix (⠨ italic,
 *   ⠘ bold, ⠸ underline, ⠈ script, and five transcriber-defined ones), ⠂
 *   for a word, ⠆ for a symbol, ⠶ for a passage, and ⠄ for the terminator.
 *   liblouis reads them, but misreads the contraction just before a
 *   terminator (`read_ueb`).
 * Which code, if either, a table writes each class in is found by
 * translating (`detect_codes`), never by its name.
 */
enum { CODE_NONE = 0, CODE_EBAE, CODE_UEB };

/* Whose rules a table writes print by, where TextMouth mends what liblouis
   wrote (`mend_cells`): American braille's (EBAE), British braille's, those of
   English UEB, or any other's, which stays as liblouis writes it. */
enum { RULES_OTHER = 0, RULES_AMERICAN, RULES_BRITISH, RULES_UEB };

/* Tables which mix computer signs into literary braille (`computer_signs`). The print of mainland China's, Taiwan's and
   Iran's is settled too before it is written. */
enum { SIGNS_NONE = 0, SIGNS_ONLY, SIGNS_MAINLAND, SIGNS_TAIWAN, SIGNS_PERSIAN };

/*
 * The emphasis classes the protocol carries, by the names liblouis's tables
 * give them, each with TextMouth's flag for it and its prefix in the two
 * codes' signs (none when the code has no sign of its own for the class).
 * liblouis numbers a table's classes in the order the table declares them,
 * so the same bit means "script" in one table and "transnote" in another;
 * names are the only thing tables share. The five transcriber-defined
 * typefaces share one flag, and a flag written forward goes to the first
 * readable class listed with it ("trans1" for TMB_EMPHASIS_TRANSCRIBER in
 * UEB). Classes not listed here, such as UEB's "transnote" (a transcriber's
 * note, no typeface of the print), are not carried: liblouis still reads
 * their indicators as indicators, and the text they mark comes back plain.
 */
static const struct {
	const char *name;
	unsigned flag;
	/* EBAE's sign for one word, which also comes before a passage's last
	   word; the passage's own sign is this and ⠨. */
	widechar ebae[2];
	int ebae_length;
	/* UEB's prefix, which ⠂, ⠆, ⠶, or ⠄ follows. */
	widechar ueb[2];
	int ueb_length;
} EMPHASIS_CLASSES[] = {
		{"italic", TMB_EMPHASIS_ITALIC, {CELL_46}, 1, {CELL_46}, 1},
		{"bold", TMB_EMPHASIS_BOLD, {CELL_456, CELL_46}, 2, {CELL_45}, 1},
		{"underline", TMB_EMPHASIS_UNDERLINE, {0}, 0, {CELL_456}, 1},
		{"script", TMB_EMPHASIS_SCRIPT, {0}, 0, {CELL_4}, 1},
		{"trans1", TMB_EMPHASIS_TRANSCRIBER, {0}, 0, {CELL_4, CELL_3456}, 2},
		{"trans2", TMB_EMPHASIS_TRANSCRIBER, {0}, 0, {CELL_45, CELL_3456}, 2},
		{"trans3", TMB_EMPHASIS_TRANSCRIBER, {0}, 0, {CELL_456, CELL_3456}, 2},
		{"trans4", TMB_EMPHASIS_TRANSCRIBER, {0}, 0, {CELL_5, CELL_3456}, 2},
		{"trans5", TMB_EMPHASIS_TRANSCRIBER, {0}, 0, {CELL_46, CELL_3456}, 2},
};
#define EMPHASIS_CLASS_COUNT (sizeof EMPHASIS_CLASSES / sizeof EMPHASIS_CLASSES[0])

/*
 * The hyphens, dashes and quotation marks of typeset books, each with what a table that has no cells for it is given in
 * its place: the first of these that it has cells for. liblouis writes the code of a character it doesn't know, and wrote
 * "well‐known" as "well'\x2010'known" with 62 of the app's 181 tables, German's and American braille's among them (B336).
 */
static const widechar TYPESET_MARKS[][4] = {
		{0x2010, '-'},                 /* ‐ */
		{0x2011, '-'},                 /* the one at which no line may end */
		{0x2012, '-'},                 /* ‒ between figures */
		{0x2013, 0x2014, '-'},         /* – */
		{0x2014, 0x2013, '-'},         /* — */
		{0x2015, 0x2014, 0x2013, '-'}, /* ― */
		{0x2212, '-'},                 /* − */
		{0x2018, '\''},                /* ‘ */
		{0x2019, '\''},                /* ’ */
		{0x201A, 0x2018, '\''},        /* ‚ */
		{0x2039, 0x2018, '\''},        /* ‹ */
		{0x203A, 0x2019, '\''},        /* › */
		{0x201C, '"'},                 /* “ */
		{0x201D, '"'},                 /* ” */
		{0x201E, 0x201C, '"'},         /* „ */
		{0xAB, 0x201C, '"'},           /* « */
		{0xBB, 0x201D, '"'},           /* » */
};
#define TYPESET_MARK_COUNT (sizeof TYPESET_MARKS / sizeof TYPESET_MARKS[0])

/*
 * The loaded table's emphasis: for each class of EMPHASIS_CLASSES, its
 * typeform bit in the table (0 when the table has no such class), the code
 * the table writes it in (`detect_codes`), and whether it is read back
 * exactly with this table (`check_readable`). Both directions carry only
 * the readable classes: `forward` writes no indicator `back` could not
 * read, and `back` reports no emphasis it may have misread.
 */
typedef struct {
	formtype bit[EMPHASIS_CLASS_COUNT];
	int code[EMPHASIS_CLASS_COUNT];
	int readable[EMPHASIS_CLASS_COUNT];
	/* For a table that writes EBAE's signs: for each of the four signs
	   (EBAE_ITALIC_WORD to EBAE_BOLD_PASSAGE) and each six-dot cell, whether
	   liblouis, reading as `back` read before the EBAE pass, writes nothing
	   for the sign before that cell (`find_strippable_signs`). */
	unsigned char strippable[4][64];
	/* For a table that writes EBAE's or UEB's signs: whether it is contracted,
	   which reads the six word signs ⠯ ⠿ ⠷ ⠮ ⠾ ⠁ alone as "and", "for", "of",
	   "the", "with", and "a" (`reads_word_signs`), and so is given the
	   fixes of `fix_ebae_cells` or `fix_ueb_word`. */
	int contracted;
	/* Whether the table reads ⠰ and ⠄ as English braille does
	   (`reads_letter_sign`), and so may be given them for what liblouis misreads. */
	int has_letter_sign;
	/* For a table that writes EBAE's signs: whether its numbers are given
	   a sign after each mark before liblouis reads them (`sign_numbers`,
	   `reads_signed_numbers`). */
	int signs_numbers;
	/* Whose rules the table writes print by (`print_rules`), and whether it writes contractions (`writes_contractions`). */
	int rules;
	int is_written_contracted;
	/* A single sign for every unknown character, or, in a few tables, different eight-dot
	   signs for different characters. Both need the cells of liblouis's escapes. */
	widechar unknown_sign;
	int computer_signs;
	widechar escape_cells[128];
	/* What the table is given for each of TYPESET_MARKS when it writes (`look_up_typeset_marks`). */
	widechar settled_marks[TYPESET_MARK_COUNT];
} table_emphasis;

/* The EBAE signs, as indexes of `table_emphasis.strippable`: italic's word
   sign ⠨ and passage sign ⠨⠨, and bold's ⠸⠨ and ⠸⠨⠨. */
enum { EBAE_ITALIC_WORD = 0, EBAE_ITALIC_PASSAGE, EBAE_BOLD_WORD, EBAE_BOLD_PASSAGE };

/*
 * A translation liblouis made (`translate`), or a reading pass made with it
 * (`read_braille`), which `free_translation` frees.
 */
typedef struct {
	/* The output: braille forward, print back. */
	widechar *chars;
	/* How many characters `chars` holds. */
	int length;
	/* Back, when the emphasis is read: each output character's typeform, in
	   the table's bits; otherwise NULL. */
	formtype *typeform;
	/* For each output character, the input character where the rule that
	   wrote it began (liblouis's inputPos). */
	int *input_pos;
	/* Back: for each input cell, the first output character of the rule it
	   is in, or of the next rule when its own wrote none, at most the last
	   character (liblouis's outputPos). */
	int *output_pos;
} translation;

/*
 * Decodes the UTF-8 bytes `bytes[0..count)` into `out`, which holds at least
 * `count` widechars (a UTF-8 sequence is never shorter than the character it
 * encodes). Stores the number of characters in `*length`. Returns 0 for
 * well-formed UTF-8 with no NUL, -1 for anything else: a stray continuation
 * byte, a truncated or overlong sequence, a surrogate, a value past
 * U+10FFFF, or a NUL, at which liblouis would stop reading.
 */
static int
decode_utf8(const unsigned char *bytes, size_t count, widechar *out, size_t *length) {
	size_t i = 0, n = 0;
	while (i < count) {
		unsigned char lead = bytes[i];
		uint32_t value;
		size_t extra;
		if (lead == 0) return -1;
		if (lead < 0x80) {
			value = lead;
			extra = 0;
		} else if ((lead & 0xE0) == 0xC0) {
			value = lead & 0x1F;
			extra = 1;
		} else if ((lead & 0xF0) == 0xE0) {
			value = lead & 0x0F;
			extra = 2;
		} else if ((lead & 0xF8) == 0xF0) {
			value = lead & 0x07;
			extra = 3;
		} else {
			return -1;
		}
		/* The sequence's last byte must be inside the line. */
		if (i + extra >= count) return -1;
		for (size_t k = 1; k <= extra; k++) {
			unsigned char next = bytes[i + k];
			if ((next & 0xC0) != 0x80) return -1;
			value = (value << 6) | (next & 0x3F);
		}
		/* The shortest form only, no surrogates, nothing past U+10FFFF. */
		if ((extra == 1 && value < 0x80) || (extra == 2 && value < 0x800) ||
				(extra == 3 && value < 0x10000) || (value >= 0xD800 && value <= 0xDFFF) ||
				value > 0x10FFFF)
			return -1;
		out[n++] = (widechar)value;
		i += extra + 1;
	}
	*length = n;
	return 0;
}

/*
 * Writes the characters `chars[0..count)` to `file` as UTF-8, then a line
 * feed. Returns 0, or -1 when the file cannot take them. A character that
 * cannot be one (past U+10FFFF, or a surrogate) is written as U+FFFD, the
 * replacement character, so a line is never lost to one bad character.
 */
static int
write_line(FILE *file, const widechar *chars, size_t count) {
	for (size_t i = 0; i < count; i++) {
		uint32_t value = chars[i];
		unsigned char bytes[4];
		size_t size;
		if (value > 0x10FFFF || (value >= 0xD800 && value <= 0xDFFF)) value = 0xFFFD;
		if (value < 0x80) {
			bytes[0] = (unsigned char)value;
			size = 1;
		} else if (value < 0x800) {
			bytes[0] = (unsigned char)(0xC0 | (value >> 6));
			bytes[1] = (unsigned char)(0x80 | (value & 0x3F));
			size = 2;
		} else if (value < 0x10000) {
			bytes[0] = (unsigned char)(0xE0 | (value >> 12));
			bytes[1] = (unsigned char)(0x80 | ((value >> 6) & 0x3F));
			bytes[2] = (unsigned char)(0x80 | (value & 0x3F));
			size = 3;
		} else {
			bytes[0] = (unsigned char)(0xF0 | (value >> 18));
			bytes[1] = (unsigned char)(0x80 | ((value >> 12) & 0x3F));
			bytes[2] = (unsigned char)(0x80 | ((value >> 6) & 0x3F));
			bytes[3] = (unsigned char)(0x80 | (value & 0x3F));
			size = 4;
		}
		if (fwrite(bytes, 1, size, file) != size) return -1;
	}
	return fputc('\n', file) == EOF ? -1 : 0;
}

/*
 * Writes the code line of a record to `file`: the code of each of
 * `flags[0..count)`, TextMouth's flags for each character, then a line
 * feed; or the line feed alone when every flag is 0 (or `flags` is NULL), as
 * the protocol writes a text with no emphasis. Returns 0, or -1 when the
 * file cannot take them.
 */
static int
write_codes(FILE *file, const unsigned char *flags, size_t count) {
	int any = 0;
	for (size_t i = 0; flags != NULL && i < count && !any; i++) any = flags[i] != 0;
	for (size_t i = 0; any && i < count; i++)
		if (fputc(TMB_EMPHASIS_CODE_PLAIN + flags[i], file) == EOF) return -1;
	return fputc('\n', file) == EOF ? -1 : 0;
}

/*
 * Whether the line `line[0..bytes)`, as `getline` read it, is the protocol's
 * header, with or without its line feed.
 */
static int
is_header(const char *line, size_t bytes) {
	size_t length = strlen(TMB_PROTOCOL_HEADER);
	if (bytes > 0 && line[bytes - 1] == '\n') bytes--;
	return bytes == length && memcmp(line, TMB_PROTOCOL_HEADER, length) == 0;
}

/*
 * Whether `name` is a bare file name that can only name a file inside the
 * tables folder: not empty, not starting with a dot, and holding no slash
 * and no comma (liblouis reads a comma as the start of another table).
 */
int
tmb_is_bare_table_name(const char *name) {
	if (name[0] == '\0' || name[0] == '.') return 0;
	return strchr(name, '/') == NULL && strchr(name, ',') == NULL;
}

/* Frees what `t` holds, and empties it. */
static void
free_translation(translation *t) {
	free(t->chars);
	free(t->typeform);
	free(t->input_pos);
	free(t->output_pos);
	memset(t, 0, sizeof *t);
}

/*
 * Translates `in[0..length)` with the table named `table` (already loaded by
 * `tmb_load_table`, which liblouis keeps by that name), forward (print to
 * braille) or back, into `*result`, which the caller frees with
 * `free_translation`. Returns 1, or 0 when liblouis fails, leaving `*result`
 * empty. The braille
 * side is Unicode braille: dotsIO with ucBrl makes liblouis read each input
 * cell's dots from the low byte of U+28xx and write each output cell as
 * U+2800 plus its dots, with no display table in between.
 *
 * Emphasis travels in typeform arrays of the table's own bits:
 * - Forward, `in_typeform` holds each input character's emphasis, or is
 *   NULL for a paragraph with none, which then translates exactly as it did
 *   before protocol 2. liblouis writes the indicators the table's rules
 *   give, such as UEB's word, passage, and terminator indicators, and
 *   nothing from a table with no rules for the class (the bits it is given
 *   are only of readable classes: `typeform_for_flags`). liblouis also WRITES
 *   into the array it is given, a '0' or '8' for each output cell
 *   (lou_translateString.c), however long the output is, so the array
 *   passed is a fresh copy as long as the output's room, never the
 *   caller's.
 * - Back, when `reads_emphasis` is set, liblouis is given an array, one
 *   entry for each output character, which it fills with the emphasis it
 *   finds, and which is returned in `result->typeform`. liblouis takes an
 *   emphasis indicator, such as UEB's italic word indicator ⠨⠂, as an
 *   indicator only when there is such an array to record it in; without one
 *   it writes the cells as its notation for cells it cannot translate
 *   ("\46/,"), which a listener would hear mid-sentence. Every caller reads
 *   the emphasis.
 *
 * liblouis also says where each output character came from
 * (`result->input_pos`), and back where each input cell went
 * (`result->output_pos`): the reading passes map emphasis through them
 * (`give_cells_emphasis`). Asking for them changes nothing in the translation
 * (lou_translateString and lou_backTranslateString are lou_translate and
 * lou_backTranslate without them).
 *
 * liblouis answers an output that fills its room in one of three ways: it
 * stops early, using only part of the input; it fails; or, when the text
 * holds a character the table lacks, it CUTS the output at the room, and
 * still reports success with all of the input used. The reviewer saw the
 * third: 100 emoji at the first room of 864 cells gave ok=1, used=100,
 * written=864, where 1,664 cells of room gave all 900 cells; 20 CJK
 * characters at a room of 64 also reported used=20. So a translation counts
 * only when it succeeded, used all of the input, and left at least
 * MIN_SPARE_ROOM cells of the room unwritten: a cut output ends within one
 * escape of the room's end. Even '\z0010fffd' fits in 16 cells. Otherwise
 * the line is translated again with twice the room, from FIRST_ROOM to
 * MOST_ROOM times the input's length; a line that never leaves 16 cells over
 * is a failure (exit status 5). Back-translation is held to the same rule.
 */
static int
translate(const char *table, int forward, const widechar *in, const formtype *in_typeform, int length,
		int reads_emphasis, translation *result) {
	const int mode = dotsIO | ucBrl;
	memset(result, 0, sizeof *result);
	for (int multiple = FIRST_ROOM; multiple <= MOST_ROOM; multiple *= 2) {
		/* For the longest text too, 8 * MAX_LINE + 1 (`write_braille`), this is below INT_MAX. */
		int room = length * multiple + 64;
		int wants_typeform = forward ? in_typeform != NULL : reads_emphasis;
		translation t = {0};
		int used = length;
		int written = room;
		int ok;
		t.chars = malloc((size_t)room * sizeof(widechar));
		/* calloc: the entries past the input's (forward) start plain. */
		t.typeform = wants_typeform ? calloc((size_t)room, sizeof(formtype)) : NULL;
		t.input_pos = malloc((size_t)room * sizeof(int));
		if (!forward) t.output_pos = malloc(((size_t)length + 1) * sizeof(int));
		if (t.chars == NULL || (wants_typeform && t.typeform == NULL) || t.input_pos == NULL ||
				(!forward && t.output_pos == NULL)) {
			free_translation(&t);
			return 0;
		}
		if (forward && in_typeform != NULL)
			memcpy(t.typeform, in_typeform, (size_t)length * sizeof(formtype));
		ok = forward ? lou_translate(table, in, &used, t.chars, &written, t.typeform, NULL, NULL,
							   t.input_pos, NULL, mode)
					 : lou_backTranslate(table, in, &used, t.chars, &written, t.typeform, NULL,
							   t.output_pos, t.input_pos, NULL, mode);
		if (ok && used >= length && room - written >= MIN_SPARE_ROOM) {
			t.length = written;
			/* Forward, the typeform array was only liblouis's to write in. */
			if (forward) {
				free(t.typeform);
				t.typeform = NULL;
			}
			*result = t;
			return 1;
		}
		free_translation(&t);
	}
	return 0;
}

/*
 * Whether every character of `chars[0..count)` is a Unicode braille cell,
 * which is all `back` takes: an ASCII space would be read as dot 6, since
 * dotsIO takes a cell's dots from its low byte.
 */
static int
all_braille(const widechar *chars, size_t count) {
	for (size_t i = 0; i < count; i++)
		if (chars[i] < BRAILLE_FIRST || chars[i] > BRAILLE_LAST) return 0;
	return 1;
}

/*
 * The table's typeform bits for TextMouth's flags `flags`: for each flag,
 * the bit of the first readable class EMPHASIS_CLASSES lists with it
 * (including the American signs we write ourselves after translation), and
 * nothing for a flag with no readable class, so a table liblouis cannot read
 * back, or that has no such class, writes plain braille (October 21, 2026,
 * review E2: EBAE's indicators, written, came back as stray periods and
 * ">" signs, and some of this Mac's tables' as ";", "_", or U+007F around a
 * word, so reading TextMouth's own export changed its words).
 */
static formtype
typeform_for_flags(const table_emphasis *emphasis, unsigned flags) {
	formtype typeform = 0;
	unsigned done = 0;
	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++) {
		unsigned flag = EMPHASIS_CLASSES[i].flag;
		if (!emphasis->readable[i] && !(emphasis->rules == RULES_AMERICAN && emphasis->code[i] == CODE_EBAE)) continue;
		if ((flags & flag) && !(done & flag)) typeform |= emphasis->bit[i];
		done |= flag;
	}
	return typeform;
}

/*
 * TextMouth's flags for the table's typeform bits `typeform`, as `back`
 * reports them: the readable classes, and the classes the EBAE pass reads
 * (`read_ebae`), which are not readable, since liblouis's EBAE writes some
 * signs (⠨ before a to j) that the pass leaves to it, but whose signs the
 * pass reads only where they cannot be anything else.
 */
static unsigned
flags_for_typeform(const table_emphasis *emphasis, formtype typeform) {
	unsigned flags = 0;
	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++)
		if ((emphasis->readable[i] || emphasis->code[i] == CODE_EBAE) && (typeform & emphasis->bit[i]))
			flags |= EMPHASIS_CLASSES[i].flag;
	return flags;
}

/* Whether the table writes any class in `code` (`detect_codes`). */
static int
uses_code(const table_emphasis *emphasis, int code) {
	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++)
		if (emphasis->code[i] == code) return 1;
	return 0;
}

/*
 * Whether `cells[i..end)` begins with the `length` cells of `sign`.
 */
static int
has_cells(const widechar *cells, int i, int end, const widechar *sign, int length) {
	return length > 0 && i + length <= end &&
			memcmp(cells + i, sign, (size_t)length * sizeof(widechar)) == 0;
}

/*
 * Puts `length` cells of `cells` at `kept[count..]`, each with the typeform
 * `emphasis` at the same place in `bits`, and returns the new count.
 */
static int
keep(widechar *kept, formtype *bits, int count, const widechar *cells, int length, formtype emphasis) {
	for (int k = 0; k < length; k++) {
		kept[count] = cells[k];
		bits[count++] = emphasis;
	}
	return count;
}

/*
 * Splits the emphasis of the characters `t->chars[first..last)`, which one
 * rule wrote from the cells `cells[start..next)` read together, where the
 * cells' emphasis changes (`give_cells_emphasis`). At each cell b whose
 * emphasis differs from the cell's before it, the cells from the start of
 * their word to b are translated alone; when what they give begins the
 * word's characters and ends inside the rule's, the rule's characters from
 * there on take b's emphasis. Otherwise nothing is split there, and those
 * characters keep the emphasis before.
 *
 * A cell liblouis reads as an indicator, which writes nothing, begins the
 * rule after it (liblouis's inputPos names the first cell of all those
 * that wrote nothing before a rule), so an indicator's emphasis is never
 * taken for a change inside the rule before it.
 */
static void
split_rule(const char *table, const widechar *cells, const formtype *bits, const translation *t,
		formtype *typeform, int first, int last, int start, int next) {
	/* The word's first cell, and its first character. */
	int word = start;
	int word_first = first;
	while (word > 0 && cells[word - 1] != CELL_BLANK) word--;
	while (word_first > 0 && t->input_pos[word_first - 1] >= word) word_first--;
	for (int b = start + 1; b < next; b++) {
		translation prefix;
		int split;
		if (bits[b] == bits[b - 1]) continue;
		if (!translate(table, 0, cells + word, NULL, b - word, 1, &prefix)) continue;
		split = word_first + prefix.length;
		if (split > first && split < last &&
				memcmp(t->chars + word_first, prefix.chars, (size_t)prefix.length * sizeof(widechar)) == 0)
			for (int k = split; k < last; k++) typeform[k] = bits[b];
		free_translation(&prefix);
	}
}

/*
 * Gives each character of `t`, the translation back of `cells[0..n)` whose
 * cell k is in the emphasis `bits[k]` (the table's bits), the emphasis of
 * the cell where the rule that wrote it began (`t->input_pos`), and splits
 * a rule that read cells of different emphasis together where the emphasis
 * changes (`split_rule`): contracted UEB reads "can't" from ⠉⠄⠞ as one
 * rule, whose "can" may be italic and "'t" not. The typeform liblouis read
 * from the indicators is replaced, but for its bits in `from_liblouis`,
 * which are kept: the classes no pass reads, such as EBAE's underline,
 * which liblouis writes and reads back itself. Returns 0 when memory runs
 * out.
 */
static int
give_cells_emphasis(const char *table, const widechar *cells, const formtype *bits, int n,
		formtype from_liblouis, translation *t) {
	formtype *typeform = calloc((size_t)t->length + 1, sizeof *typeform);
	int first = 0;
	if (typeform == NULL) return 0;
	while (first < t->length) {
		int start = t->input_pos[first];
		int last = first;
		int next;
		while (last < t->length && t->input_pos[last] == start) last++;
		next = last < t->length ? t->input_pos[last] : n;
		for (int k = first; k < last; k++) typeform[k] = start >= 0 && start < n ? bits[start] : 0;
		if (start >= 0 && next <= n && next - start > 1)
			split_rule(table, cells, bits, t, typeform, first, last, start, next);
		first = last;
	}
	for (int k = 0; t->typeform != NULL && k < t->length; k++) typeform[k] |= t->typeform[k] & from_liblouis;
	free(t->typeform);
	t->typeform = typeform;
	return 1;
}

/*
 * Translates `cells[0..n)` back to print into `*result` (`translate`), and writes a
 * single quotation mark, ⠠⠦ or UEB's ⠠⠴, as an apostrophe: liblouis's EBAE reads
 * the opening one as a backtick, and its UEB reads both as double ones (DR12).
 * `quotes` says that the cells are these marks for the table (`has_letter_sign`).
 * Returns 1, or 0 when liblouis fails.
 */
static int
read_cells(const char *table, int quotes, const widechar *cells, int n, translation *result) {
	if (!translate(table, 0, cells, NULL, n, 1, result)) return 0;
	for (int k = 0; quotes && k < result->length; k++) {
		int at = result->input_pos[k];
		int is_quote = result->chars[k] == '`' || result->chars[k] == '"';
		if (is_quote && at + 1 < n && cells[at] == CELL_6 && (cells[at + 1] == CELL_236 || cells[at + 1] == CELL_356))
			result->chars[k] = '\'';
	}
	return 1;
}

/*
 * Reads the cells a reading pass kept, `kept[0..count)`, cell k in the
 * emphasis `bits[k]`, back to print into `*result`, the end of both passes
 * (`read_ebae`, `read_ueb`): liblouis reads them with a typeform array, and
 * each character takes its cell's emphasis, keeping liblouis's own bits in
 * `from_liblouis` (`give_cells_emphasis`). Returns 1, or 0 when a
 * translation fails, leaving `*result` empty.
 */
static int
read_kept_cells(const char *table, int quotes, const widechar *kept, const formtype *bits, int count,
		formtype from_liblouis, translation *result) {
	int ok = read_cells(table, quotes, kept, count, result) &&
			give_cells_emphasis(table, kept, bits, count, from_liblouis, result);
	if (!ok) free_translation(result);
	return ok;
}

/* MARK: - Which code a table writes */

/* The words `detect_codes` translates: lowercase words that every bundled
   table writes the same way alone and emphasized, with a blank cell between
   each two, the second word the one emphasized alone, and the second to the
   fifth the longest passage tried (EBAE's shortest, four words). */
static const char CODE_PROBE[] = "alpha bravo charlie delta echo foxtrot";
#define CODE_PROBE_WORDS 6

/*
 * Cells `matches_with_signs` expects in the emphasized braille that the plain
 * braille lacks: `length` cells of `cells`, before the plain cell at `at`
 * (the plain braille's length, for the end).
 */
typedef struct {
	int at;
	widechar cells[4];
	int length;
} added_sign;

/*
 * Whether `actual[0..actual_length)` is `plain[0..n)` with exactly the cells
 * of each of `signs[0..count)` added, and nothing else; `signs` are in the
 * order of their places.
 */
static int
matches_with_signs(const widechar *actual, int actual_length, const widechar *plain, int n,
		const added_sign *signs, int count) {
	int a = 0;
	int next = 0;
	for (int i = 0; i <= n; i++) {
		for (; next < count && signs[next].at == i; next++)
			for (int k = 0; k < signs[next].length; k++)
				if (a >= actual_length || actual[a++] != signs[next].cells[k]) return 0;
		if (i < n && (a >= actual_length || actual[a++] != plain[i])) return 0;
	}
	return a == actual_length;
}

/*
 * An added sign before the plain cell `at`: the `length` cells of `prefix`,
 * then `last` unless it is 0.
 */
static added_sign
sign_with(int at, const widechar *prefix, int length, widechar last) {
	added_sign sign = {at, {0}, 0};
	for (int k = 0; k < length && k < 3; k++) sign.cells[sign.length++] = prefix[k];
	if (last != 0) sign.cells[sign.length++] = last;
	return sign;
}

/*
 * The emphasized braille of the code probe, the class with the table's bit
 * `bit` on its words `first` to `last` and the spaces between them, into
 * `*result`. Returns 1, or 0 when liblouis fails.
 */
static int
translate_marked_probe(const char *table, formtype bit, int first, int last, translation *result) {
	widechar probe[sizeof CODE_PROBE];
	formtype marks[sizeof CODE_PROBE];
	int word = 0;
	int length = (int)strlen(CODE_PROBE);
	for (int i = 0; i < length; i++) {
		probe[i] = (widechar)(unsigned char)CODE_PROBE[i];
		if (CODE_PROBE[i] == ' ') word++;
		marks[i] = word >= first && word <= last && !(CODE_PROBE[i] == ' ' && word == first) ? bit : 0;
	}
	return translate(table, 1, probe, marks, length, 0, result);
}

/*
 * Whether `table` writes class `index` in `code`'s signs, given the code
 * probe's plain braille `plain[0..n)`, whose words begin at `starts` and end
 * before `ends`. The probe, translated with the class on its second word,
 * then on a passage beginning there, must be the plain braille with only the
 * code's signs added:
 * - EBAE: the word's sign before the word; the passage's sign (the word's
 *   sign and ⠨) before the first of four words, and the word's sign before
 *   the last.
 * - UEB: the word indicator (prefix and ⠂) before the word; the passage
 *   indicator (prefix and ⠶) before the first of three words, and the
 *   terminator (prefix and ⠄) after the last.
 */
static int
writes_code(const char *table, const table_emphasis *emphasis, size_t index, int code,
		const widechar *plain, int n, const int *starts, const int *ends) {
	int ebae = code == CODE_EBAE;
	const widechar *prefix = ebae ? EMPHASIS_CLASSES[index].ebae : EMPHASIS_CLASSES[index].ueb;
	int length = ebae ? EMPHASIS_CLASSES[index].ebae_length : EMPHASIS_CLASSES[index].ueb_length;
	int last = ebae ? 4 : 3;
	added_sign word[1];
	added_sign passage[2];
	translation marked;
	int matches;
	if (length == 0 || emphasis->bit[index] == 0) return 0;
	word[0] = sign_with(starts[1], prefix, length, ebae ? 0 : CELL_2);
	passage[0] = sign_with(starts[1], prefix, length, ebae ? CELL_46 : CELL_2356);
	passage[1] = ebae ? sign_with(starts[last], prefix, length, 0)
					  : sign_with(ends[last], prefix, length, CELL_3);
	if (!translate_marked_probe(table, emphasis->bit[index], 1, 1, &marked)) return 0;
	matches = matches_with_signs(marked.chars, marked.length, plain, n, word, 1);
	free_translation(&marked);
	if (!matches || !translate_marked_probe(table, emphasis->bit[index], 1, last, &marked)) return 0;
	matches = matches_with_signs(marked.chars, marked.length, plain, n, passage, 2);
	free_translation(&marked);
	return matches;
}

/*
 * Whether `table` reads the cell `cell` standing alone, with no emphasis
 * read, as one ASCII punctuation character, such as English EBAE's ⠨ as ".",
 * and not as a letter of its own.
 */
static int
reads_cell_as_punctuation(const char *table, widechar cell) {
	translation print;
	int punctuation;
	if (!translate(table, 0, &cell, NULL, 1, 0, &print)) return 0;
	punctuation = print.length == 1 && print.chars[0] > ' ' && print.chars[0] < 0x7F &&
			!(print.chars[0] >= '0' && print.chars[0] <= '9') &&
			!((print.chars[0] | 0x20) >= 'a' && (print.chars[0] | 0x20) <= 'z');
	free_translation(&print);
	return punctuation;
}

/*
 * Whether `table` reads each of the six cells that stand for the words "and"
 * ⠯, "for" ⠿, "of" ⠷, "the" ⠮, "with" ⠾, and "a" ⠁, alone, as that word:
 * the table is contracted (grade 2) braille, whose wordsigns EBAE writes
 * together, "ofthe" as ⠷⠮, with no space (`fix_ebae_cells`).
 */
static int
reads_word_signs(const char *table) {
	static const struct {
		widechar cell;
		const char *word;
	} signs[] = {{CELL_AND, "and"}, {CELL_FOR, "for"}, {CELL_OF, "of"}, {CELL_THE, "the"},
			{CELL_WITH, "with"}, {CELL_A, "a"}};
	for (size_t k = 0; k < sizeof signs / sizeof signs[0]; k++) {
		widechar cell = signs[k].cell;
		translation print;
		size_t length = strlen(signs[k].word);
		int same;
		if (!translate(table, 0, &cell, NULL, 1, 0, &print)) return 0;
		same = (size_t)print.length == length;
		for (size_t c = 0; same && c < length; c++) same = print.chars[c] == (widechar)signs[k].word[c];
		free_translation(&print);
		if (!same) return 0;
	}
	return 1;
}

/*
 * Whether `table` reads ⠰ as nothing but the sign that the cell after it is a letter,
 * and ⠄ as an apostrophe: "a'" ⠰⠁⠄. Tables of other languages take in UEB's
 * indicators and have letters of their own for these cells, such as the Chinese and
 * the Lao one, and American grade 3 reads ⠰ as a semicolon.
 */
static int
reads_letter_sign(const char *table) {
	const widechar cells[] = {CELL_56, CELL_A, CELL_3};
	translation print;
	int same;
	if (!translate(table, 0, cells, NULL, 3, 0, &print)) return 0;
	same = print.length == 2 && print.chars[0] == 'a' && print.chars[1] == '\'';
	free_translation(&print);
	return same;
}

/*
 * Fills `emphasis->strippable`: for each EBAE sign and each six-dot cell X,
 * whether liblouis, reading with a typeform array as `back` read before the
 * EBAE pass, reads the sign and X, standing alone, exactly as it reads X
 * alone, so that it drops the sign there and the pass may leave it out
 * without changing a word. Where liblouis reads the cells as a sign of
 * print ("=" for ⠨⠅, ">" for ⠨⠂, "µ" for ⠨⠍) or as a period before a word
 * (⠨ before a to j), `ebae_signs_at` needs the word to decide.
 */
static void
find_strippable_signs(const char *table, table_emphasis *emphasis) {
	static const widechar signs[4][3] = {
			{CELL_46}, {CELL_46, CELL_46}, {CELL_456, CELL_46}, {CELL_456, CELL_46, CELL_46}};
	static const int lengths[4] = {1, 2, 2, 3};
	memset(emphasis->strippable, 0, sizeof emphasis->strippable);
	for (int dots = 1; dots < 64; dots++) {
		widechar next = CELL((unsigned)dots);
		translation alone;
		if (!translate(table, 0, &next, NULL, 1, 1, &alone)) continue;
		for (int sign = 0; sign < 4; sign++) {
			widechar both[4];
			translation read;
			memcpy(both, signs[sign], (size_t)lengths[sign] * sizeof(widechar));
			both[lengths[sign]] = next;
			if (!translate(table, 0, both, NULL, lengths[sign] + 1, 1, &read)) continue;
			emphasis->strippable[sign][dots] = read.length == alone.length &&
					memcmp(read.chars, alone.chars, (size_t)read.length * sizeof(widechar)) == 0;
			free_translation(&read);
		}
		free_translation(&alone);
	}
}

/*
 * Sets `emphasis->code` for each class the table has: the code whose signs
 * liblouis writes it in (`writes_code`), or none. Found by translating, as
 * `check_readable` judges, so that one of this Mac's tables is judged by
 * what its own rules write: one that writes EBAE's or UEB's signs is read
 * with that code's pass, and any other as before.
 */
static void
detect_codes(const char *table, table_emphasis *emphasis) {
	widechar probe[sizeof CODE_PROBE];
	int length = (int)strlen(CODE_PROBE);
	int starts[CODE_PROBE_WORDS];
	int ends[CODE_PROBE_WORDS];
	int words = 0;
	translation plain;
	for (int i = 0; i < length; i++) probe[i] = (widechar)(unsigned char)CODE_PROBE[i];
	if (!translate(table, 1, probe, NULL, length, 0, &plain)) return;
	/* The plain braille's words: one blank cell between each two, as many
	   as the probe's, or the table is not judged. */
	for (int i = 0; i <= plain.length && words <= CODE_PROBE_WORDS; i++) {
		int blank = i == plain.length || plain.chars[i] == CELL_BLANK;
		int begins = i < plain.length && !blank && (i == 0 || plain.chars[i - 1] == CELL_BLANK);
		if (begins && words < CODE_PROBE_WORDS) starts[words] = i;
		if (begins) words++;
		if (blank && (i == 0 || plain.chars[i - 1] == CELL_BLANK)) words = CODE_PROBE_WORDS + 1;
		if (blank && words >= 1 && words <= CODE_PROBE_WORDS) ends[words - 1] = i;
	}
	for (size_t k = 0; words == CODE_PROBE_WORDS && k < EMPHASIS_CLASS_COUNT; k++) {
		if (writes_code(table, emphasis, k, CODE_EBAE, plain.chars, plain.length, starts, ends))
			emphasis->code[k] = CODE_EBAE;
		else if (writes_code(table, emphasis, k, CODE_UEB, plain.chars, plain.length, starts, ends))
			emphasis->code[k] = CODE_UEB;
	}
	free_translation(&plain);
	/* EBAE's signs mean emphasis only where ⠨ is no letter: English EBAE
	   reads ⠨ alone as a period, but the Bharati tables, which also write
	   italic as ⠨ before a word, read it as the letter "kh" (ख, ਖ), and a pass
	   there would drop the letter from every word it begins (review,
	   October 24, 2026). */
	if (uses_code(emphasis, CODE_EBAE) && !reads_cell_as_punctuation(table, CELL_46))
		for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++)
			if (emphasis->code[k] == CODE_EBAE) emphasis->code[k] = CODE_NONE;
	if (uses_code(emphasis, CODE_EBAE)) find_strippable_signs(table, emphasis);
	emphasis->has_letter_sign = reads_letter_sign(table);
	emphasis->contracted = (uses_code(emphasis, CODE_EBAE) ||
			(uses_code(emphasis, CODE_UEB) && emphasis->has_letter_sign)) && reads_word_signs(table);
}

/* MARK: - EBAE's cells */

/* The 64 cells of six dots as North American Braille ASCII writes them, the letters in
   lowercase. A sign's place is the number that its dots are. */
static const char CELL_SIGNS[] = " a1b'k2l@cif/msp\"e3h9o6r^djg>ntq,*5<-u8v.%[$+x!&;:4\\0z7(_?w]#y)=";

/* The cell that `sign` stands for: 'a' to 'z', '5' for "en", '*' for "ch", and so on. */
static widechar
letter_cell(char sign) {
	const char *place = sign == '\0' ? NULL : strchr(CELL_SIGNS, sign);
	return place == NULL ? CELL_BLANK : CELL((unsigned)(place - CELL_SIGNS));
}

/* Whether `cell` is one of the cells that `signs` name (`CELL_SIGNS`). */
static int
is_one_of(widechar cell, const char *signs) {
	return cell >= CELL_BLANK && cell <= CELL(0x3Fu) && strchr(signs, CELL_SIGNS[cell - CELL_BLANK]) != NULL;
}

/* The signs that stand for two letters in EBAE, British braille, and UEB alike, and those letters. */
static const struct {
	char sign;
	const char *letters;
} DIGRAPHS[] = {{'*', "ch"}, {'%', "sh"}, {'/', "st"}, {'?', "th"}, {':', "wh"}, {'\\', "ou"}, {'<', "gh"}};
#define DIGRAPH_COUNT (sizeof DIGRAPHS / sizeof DIGRAPHS[0])

/* The two letters that `cell` stands for, "ch" for ⠡ (`DIGRAPHS`); NULL for any other cell. */
static const char *
digraph_letters(widechar cell) {
	for (size_t k = 0; k < DIGRAPH_COUNT; k++)
		if (cell == letter_cell(DIGRAPHS[k].sign)) return DIGRAPHS[k].letters;
	return NULL;
}

/* Whether `cell` is one of the letters a to z. */
static int
is_letter_cell(widechar cell) {
	return is_one_of(cell, "abcdefghijklmnopqrstuvwxyz");
}

/*
 * Whether `cell` is an upper sign, a letter or a contraction such as "ed" ⠫
 * or "ble" ⠼: it has dot 1 or 4, as no punctuation mark or lower sign does,
 * and dot 1, 2, or 3, as no sign that only goes before others does (⠈ ⠘ ⠨ ⠸).
 */
static int
is_upper_sign(widechar cell) {
	return (cell & (D1 | D4)) != 0 && (cell & (D1 | D2 | D3)) != 0;
}

/* Whether `cell` is one of the six cells that stand for "and", "for", "of",
   "the", "with", and "a" (`reads_word_signs`). */
static int
is_word_sign_cell(widechar cell) {
	return cell == CELL_A || cell == CELL_THE || cell == CELL_WITH || cell == CELL_OF || cell == CELL_AND ||
			cell == CELL_FOR;
}

/*
 * Whether `cell` is a punctuation mark that may end a word in EBAE: a
 * comma ⠂, semicolon ⠆, colon ⠒, period ⠲, exclamation mark ⠖, question
 * mark or opening quotation mark ⠦, closing quotation mark ⠴, parenthesis
 * ⠶, apostrophe ⠄, or hyphen ⠤, or TextMouth's own end of italics. None of
 * them is a letter or a word sign.
 */
static int
is_trailing_mark(widechar cell) {
	return cell == CELL_2 || cell == CELL_23 || cell == CELL_25 || cell == CELL_256 ||
			cell == CELL_235 || cell == CELL_236 || cell == CELL_356 || cell == CELL_2356 ||
			cell == CELL_3 || cell == CELL_36 || cell == ITALIC_ENDS;
}

/* Whether `cell` may open a word before its first letter: an emphasis
   sign ⠨, ⠸, or TextMouth's own, an opening quotation mark ⠦, a parenthesis ⠶, or a dash ⠤. */
static int
is_leading_mark(widechar cell) {
	return cell == CELL_46 || cell == CELL_456 || cell == CELL_236 || cell == CELL_2356 || cell == CELL_36 ||
			cell == ITALIC_BEGINS;
}

/* Whether every cell of `cells[0..n)` is six-dot braille, without dots 7 and
   8, or one of TextMouth's own that the app writes (APP_CELLS). */
static int
has_six_dots(const widechar *cells, int n) {
	for (int i = 0; i < n; i++)
		if ((cells[i] & OWN_DOTS) && !((cells[i] & OWN_DOTS) == OWN_DOTS && is_one_of(cells[i] & (widechar)~OWN_DOTS, APP_CELLS))) return 0;
	return 1;
}

/* Whether `cell` is a mark that may end a word (`is_trailing_mark`), or the cell of
   TextMouth's own that stands for one (`OWN_CELLS`). */
static int
is_closing_mark(widechar cell) {
	return is_trailing_mark((widechar)(cell & ~OWN_DOTS)) || cell == ITALIC_ENDS || cell == (CELL_WITH | OWN_DOTS) || cell == (CELL_6 | OWN_DOTS);
}

/* Whether `cells[i..end)` are all marks that may end a word. */
static int
only_trailing_marks(const widechar *cells, int i, int end) {
	for (; i < end; i++)
		if (!is_closing_mark(cells[i])) return 0;
	return 1;
}

/* Whether the cell `cells[i]`, in the word that begins at `cells[start]`, opens
   a word: only marks that open one stand before it, the ⠠ of "[" ⠠⠶, the ⠈ that
   liblouis writes before a mark, and "to" ⠖, "into" ⠔⠖, and "by" ⠴ joined to it and
   to each other, "to come" ⠖⠤⠑ and "by to come" ⠴⠖⠤⠑ (the manual, 8.1d), back to
   the word's first cell or to a hyphen or dash. */
static int
opens_word(const widechar *cells, int start, int i) {
	while (i > start && (cells[i - 1] == CELL_235 || cells[i - 1] == CELL_356 || (cells[i - 1] == CELL_35 && cells[i] == CELL_235)))
		i--;
	while (i > start && cells[i - 1] != CELL_36 &&
			(is_leading_mark(cells[i - 1]) || cells[i - 1] == CELL_6 || cells[i - 1] == CELL_4))
		i--;
	return i == start || cells[i - 1] == CELL_36;
}

/* Whether the marks from `cells[i]` on, inside a word that ends at `end`, lead
   to a hyphen ⠤ and no dash, as in ""yes"-man". */
static int
is_before_hyphen(const widechar *cells, int i, int end) {
	while (i < end && is_trailing_mark(cells[i]) && cells[i] != CELL_36) i++;
	return i + 1 < end && cells[i] == CELL_36 && cells[i + 1] != CELL_36;
}

/* The cells a rewriting pass has written (`rewrite_words`, `rewrite_ueb`), with room
   for all of them. */
typedef struct {
	widechar *cells;
	int count;
	/* UEB's pass alone: the place of the cell that each was written for, or -1
	   (`put_gap`), and that of the next one to write. */
	int *places;
	int at;
} cell_list;

/* Appends `cell` to `out`. */
static void
put_cell(cell_list *out, widechar cell) {
	if (out->places != NULL) out->places[out->count] = out->at;
	out->cells[out->count++] = cell;
}

/* Appends the cells `cells[from..to)` to `out`. */
static void
put_cells(cell_list *out, const widechar *cells, int from, int to) {
	for (int k = from; k < to; k++) {
		out->at = k;
		put_cell(out, cells[k]);
	}
}

/* Appends the cells that `letters` stands for (`letter_cell`). */
static void
put_letters(cell_list *out, const char *letters) {
	for (; *letters != '\0'; letters++) put_cell(out, letter_cell(*letters));
}

/* MARK: - Reading EBAE */

/*
 * The length of the opening punctuation at `cells[i..end)` that may stand
 * before an EBAE sign, with more of its word after it: an opening
 * parenthesis ⠶ or bracket ⠠⠶, an opening quotation mark ⠦ or ⠠⠦ (or its own
 * cell, `put_own_letters`), or a dash ⠤⠤, which come before the sign in that
 * order (EBAE 15.1a(2), 15.7: ⠦⠨⠠⠓⠑⠇⠏⠖⠴ for "Help!" emphasized in quotation
 * marks); 0 for none.
 */
static int
opening_punctuation(const widechar *cells, int i, int end) {
	static const struct {
		widechar cells[2];
		int length;
	} marks[] = {
			{{CELL_2356}, 1},
			{{CELL_6, CELL_2356}, 2},
			{{CELL_236}, 1},
			{{CELL_6, CELL_236}, 2},
			{{CELL_6 | OWN_DOTS}, 1},
			{{CELL_36, CELL_36}, 2},
	};
	for (size_t k = 0; k < sizeof marks / sizeof marks[0]; k++)
		if (has_cells(cells, i, end, marks[k].cells, marks[k].length) && i + marks[k].length < end)
			return marks[k].length;
	return 0;
}

/*
 * The table's bit of the class with TextMouth's flag `flag` when the table
 * writes that class in EBAE; 0 otherwise.
 */
static formtype
ebae_bit(const table_emphasis *emphasis, unsigned flag) {
	for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++)
		if (EMPHASIS_CLASSES[k].flag == flag && emphasis->code[k] == CODE_EBAE) return emphasis->bit[k];
	return 0;
}

/*
 * The length of contracted EBAE's "to" ⠖, "into" ⠔⠖, or "by" ⠴ at
 * `cells[i..end)`, with its capital sign, when it is joined to the word
 * after it, which may have a sign of its own (EBAE 15.1c(2): ⠨⠖⠠⠛⠑⠕⠗⠛⠑ is
 * "to" emphasized before George, and ⠖⠨⠞⠪⠝ "to" before town emphasized);
 * 0 otherwise. At a word's start these cells are nothing else: "ff" is only
 * inside a word, "was" (⠴) stands alone, and the punctuation they also are
 * never begins a word (in uncontracted EBAE, where they are only
 * punctuation, no word begins with them either). The word after it may be
 * another joined one ("into into mother", ⠔⠖⠔⠖⠐⠍), but never a comma or an
 * apostrophe.
 */
static int
joined_word(const widechar *cells, int i, int end) {
	int k = i;
	if (k < end && cells[k] == CELL_6) k++;
	if (k + 1 < end && cells[k] == CELL_35 && cells[k + 1] == CELL_235)
		k += 2;
	else if (k < end && (cells[k] == CELL_235 || cells[k] == CELL_356))
		k++;
	else
		return 0;
	if (k >= end || cells[k] == CELL_2 || cells[k] == CELL_3) return 0;
	return k - i;
}

/*
 * The EBAE signs found at one place (`ebae_signs_at`): how many cells they
 * take, 0 for none; the table's bits of the classes they mark the word
 * with (a word's sign, or the sign before a passage's last word); and those
 * of the passages they open.
 */
typedef struct {
	int length;
	formtype word;
	formtype opens;
	/* The context identifies the sign even in the safety net's reading. */
	int certain;
} ebae_signs;

/* Whether a mark that may open a word is at `cells[i]`, before `end` (`is_leading_mark`), or the opening single
   quotation mark ⠠⠦, which only marks part from a letter or a sign: "His." ⠠⠦⠲ is a word. */
static int
is_word_opener(const widechar *cells, int i, int end) {
	int k = i + 2;
	if (is_leading_mark(cells[i])) return 1;
	if (k >= end || cells[i] != CELL_6 || cells[i + 1] != CELL_236) return 0;
	while (k < end && (cells[k] == CELL_6 || (is_leading_mark(cells[k]) && cells[k] != CELL_36))) k++;
	return k < end && is_upper_sign(cells[k]);
}

/* The first cell of the word that begins at `cells[i]` after the marks that open it.
   A word of nothing else is "were" ⠶ or "his" ⠦, and begins with its first cell. */
static int
skip_opening_marks(const widechar *cells, int i, int end) {
	int first = i;
	while (first < end && is_word_opener(cells, first, end)) first++;
	return first < end && cells[first] != CELL_BLANK ? first : i;
}

/* The first cell of the word before the one that begins at `cells[start]`
   (`skip_opening_marks`); `*end` is set to the cell after that word, and is the same
   one where there is none. */
static int
word_before(const widechar *cells, int start, int *end) {
	int first;
	while (start > 0 && cells[start - 1] == CELL_BLANK) start--;
	*end = first = start;
	while (first > 0 && cells[first - 1] != CELL_BLANK) first--;
	return skip_opening_marks(cells, first, start);
}

/* The same of the word after the one that ends at `cells[end]`; `n` where there is none. */
static int
word_after(const widechar *cells, int end, int n) {
	while (end < n && cells[end] == CELL_BLANK) end++;
	return skip_opening_marks(cells, end, n);
}

/* Whether the word that follows the one ending at `cells[end]` in
   `cells[0..n)` begins with a capital sign, after any marks that open it. */
static int
next_word_is_capitalized(const widechar *cells, int end, int n) {
	int next = word_after(cells, end, n);
	return next < n && cells[next] == CELL_6;
}

static int spells(const widechar *cells, int from, int end, const char *letters);
static int spells_one_of(const widechar *cells, int from, int end, const char *const *words, size_t count);
static int dash_or_slash(const widechar *cells, int i, int end);
static int is_digit_cell(widechar cell);
static int counts_in_italic_passage(const widechar *cells, int start, int end, int contracted);
static int end_of_computer_braille(const widechar *cells, int i, int n, int *after);

/* A dash or slash ends this word. The marks beside it may already have
   been rewritten by sign_numbers, as in "(µ) -- now". */
static int
italic_word_end(const widechar *cells, int start, int end) {
	int stop = start;
	while (stop < end && !dash_or_slash(cells, stop, end)) stop++;
	while (stop > start && is_closing_mark(cells[stop - 1])) stop--;
	return stop;
}

/*
 * Whether the EBAE sign at `cells[sign..next)` is a sign, and not the "µ"
 * liblouis reads ⠨⠍ as: it begins its word, and ⠍ begins two cells or more
 * (before any mark that may end the word) that are no unit after a number.
 * A word of one letter, such as "m" alone, a word after a number ("5 µm",
 * "10 µmol"), and a sign inside a word ("km/µs") stay "µ". An emphasized word of two or more letters that
 * begins with m ("mama", "my") reads as emphasis, which is what it is far
 * more often (the Life of Pi braille read italic "mama" as "µama", November
 * 13, 2026); a micro unit that EBAE writes ⠨⠍ for, with no number before it,
 * reads as emphasis, as it cannot be told from it.
 */
static int
is_sign_before_m_word(const widechar *cells, int sign, int next, int end, int contracted) {
	int start = sign;
	if (cells[next] != CELL_134 || next + 1 >= end || is_closing_mark(cells[next + 1])) return 0;
	/* liblouis writes "µ" before a unit's letter with the letter sign ⠰ (µm
	   as ⠨⠍⠰⠍, µg, µs), before a capital letter with the capital sign (µL,
	   µA, µHz, µV), before "m" with ⠐ ("µmother"), and before "mol": those
	   are micro, never an emphasized word. */
	if (cells[next + 1] == CELL_56 || cells[next + 1] == CELL_6 || cells[next + 1] == CELL_5) return 0;
	int last = italic_word_end(cells, next, end);
	if (last == next + 1 || spells(cells, next + 1, last, "mol")) return 0;
	/* liblouis can write punctuation beside µ as in computer braille
	   (.M. and .M?), or prefix the mark with ⠈ (.M@6 and .M@3).
	   None supplies the second letter of a word. */
	if (last == next + 2 && is_one_of(cells[next + 1], ".@?")) return 0;
	/* A dash (EBAE I §6) can begin a word. Keep a single hyphen
	   and a slash within a possible unit, as in "km/µs". */
	while (start > 0 && cells[start - 1] != CELL_BLANK &&
			!(start >= 2 && cells[start - 2] == CELL_36 && cells[start - 1] == CELL_36)) start--;
	/* A joined "to", "into" or "by" can precede the sign of a
	   separate word (EBAE XIII §41c), as in "give it to me". */
	int k = start;
	while (k < sign && (is_leading_mark(cells[k]) || cells[k] == CELL_6)) k++;
	if (k < sign && (!contracted || joined_word(cells, k, end) != sign - k)) return 0;
	/* The preceding number still argues for a unit, even at a dash. */
	int before;
	int first = word_before(cells, start, &before);
	return first >= before || cells[first] != CELL_3456;
}

/* The signs that put an address in computer braille (`is_in_address`).
   An ending alone can also appear without its computer braille indicators. */
static const char *const ADDRESS_SIGNS[] = {
		"://", "www.", "::", "()", ".com", ".edu", ".gov", ".ini", ".mil", ".net", ".org", ".doc", ".xml", ".xsl", ".htm", ".tex",
		".txt", ".gif", ".jpg", ".png", ".wav", ".tar", ".zip",
};

/* EBAE XIII §39. The lower signs for be, enough, were, his, in and
   was can stand with an italic or capital sign, but no punctuation. */
static int
is_lower_word(const widechar *cells, int start, int end) {
	if (start < end && cells[start] == CELL_46) start++;
	if (start < end && cells[start] == CELL_6) start++;
	return start + 1 == end && is_one_of(cells[start], "257890");
}

/* EBAE II §10a puts ⠨ before the word. Rule I gives ⠲ for a period
   and §1 follows print. VII §28j spells out "equals" in general literature. liblouis uses
   ⠨ for a leading period too, and ⠨⠅ for "=". Keep a bare "=" or one
   before a number, and a likely file ending, but read ".cat" and "=ite"
   as italic "cat" and "kite". In contracted braille one cell can be an
   entire word ("can"), or the rest of one ("ing" in "king"). */
static int
is_italic_word(const widechar *cells, int i, int end, int contracted, int closes) {
	int next = i + 1;
	/* §10a does not repeat the sign inside a hyphenated word. */
	if (i && cells[i - 1] == CELL_36 && (i == 1 || cells[i - 2] != CELL_36)) return 0;
	if (cells[next] == letter_cell('k')) {
		if (next + 1 >= end || cells[next + 1] == CELL_3456 || is_closing_mark(cells[next + 1])) return 0;
		widechar second = cells[next + 1];
		return contracted ? is_upper_sign(second) || is_one_of(second, "59") : is_letter_cell(second);
	}
	if (contracted && (i == 0 || cells[i - 1] == CELL_BLANK) && is_lower_word(cells, i, end)) return 1;
	if (!is_digit_cell(cells[next])) return 0;
	/* II §10b: a passage's closing sign takes precedence over a file ending. */
	if (closes) return 1;
	/* Match a whole ending, never the beginning of a word such as "dock". */
	end = italic_word_end(cells, next, end);
	return !spells_one_of(cells, i, end, ADDRESS_SIGNS, sizeof ADDRESS_SIGNS / sizeof ADDRESS_SIGNS[0]) &&
			!spells(cells, i, end, ".exe") && !spells(cells, i, end, ".html") && !spells(cells, i, end, ".docx");
}

/*
 * Whether the pass may read the EBAE sign `sign` (EBAE_ITALIC_WORD to
 * EBAE_BOLD_PASSAGE) as a sign before the cell `next`: liblouis, reading as
 * `back` read before the pass, writes nothing for it there
 * (`find_strippable_signs`), so leaving it out keeps the words liblouis
 * reads, and only the emphasis is added. So it does before a letter of
 * TextMouth's own (`put_own_letters`), the first of "w-will".
 */
static int
may_strip(const table_emphasis *emphasis, int sign, widechar next) {
	unsigned own = next & OWN_DOTS;
	if ((own == D7 || own == D8) && is_letter_cell(next & (widechar)~OWN_DOTS)) return 1;
	return next >= BRAILLE_FIRST && next - BRAILLE_FIRST < 64 &&
			emphasis->strippable[sign][next - BRAILLE_FIRST];
}

/*
 * The EBAE signs at a place a sign may stand, `cells[i..end)` (the rest of
 * a word), while the passages `open` are open (`strip_ebae_word`):
 * italic's ⠨ and, for a passage, ⠨⠨; bold's ⠸⠨ and ⠸⠨⠨ (a bold passage
 * opens only where none is open). Signs must have a cell of their word after
 * them, and normally liblouis must drop them anyway (`may_strip`):
 * where liblouis sees print, the word or passage can identify the sign.
 * Braille Formats 2011 §5.1.4 specifies
 * ⠨⠸⠨ for both together. The reverse order from liblouis remains the
 * opening of a bold passage.
 *
 * A stated limit (verifier, October 24, 2026): liblouis writes a period
 * before a word as ⠨ wherever the word begins, and reads it back as nothing
 * before a capital or a letter past j, as it reads a sign there. So such a
 * period is read as a sign: ".NET" (⠨⠠⠠⠝⠑⠞) reads as "NET" in italic, and
 * ".the" as "the". The words are still liblouis's own, which lose the
 * period too; only the emphasis is wrong.
 */
static ebae_signs
ebae_signs_at(const table_emphasis *emphasis, const widechar *cells, int i, int end, formtype open, int italic_words) {
	const ebae_signs none = {0, 0, 0, 0};
	ebae_signs found = {0, 0, 0, 0};
	formtype italic = ebae_bit(emphasis, TMB_EMPHASIS_ITALIC);
	formtype bold = ebae_bit(emphasis, TMB_EMPHASIS_BOLD);
	int both = italic && bold && i + 2 < end && cells[i] == CELL_46 && cells[i + 1] == CELL_456 && cells[i + 2] == CELL_46;
	int has_bold = both || (bold != 0 && i + 1 < end && cells[i] == CELL_456 && cells[i + 1] == CELL_46);
	int first = both ? i + 2 : has_bold ? i + 1 : i;
	int run = 0;
	int sign;
	while (first + run < end && cells[first + run] == CELL_46) run++;
	found.length = first - i + run;
	if (run == 0 || run > 2 || i + found.length >= end) return none;
	if (has_bold) {
		if (run == 2 && (open & bold)) return none;
		sign = run == 2 ? EBAE_BOLD_PASSAGE : EBAE_BOLD_WORD;
	} else {
		if (italic == 0) return none;
		sign = run == 2 ? EBAE_ITALIC_PASSAGE : EBAE_ITALIC_WORD;
	}
	int next = i + found.length;
	if (!may_strip(emphasis, sign, cells[next])) {
		/* In a passage only its fourth or a later word can close it. */
		int closes = (open & italic) && italic_words >= 4;
		int word = sign == EBAE_ITALIC_WORD && emphasis->rules == RULES_AMERICAN &&
				(!(open & italic) || closes) && is_italic_word(cells, i, end, emphasis->contracted, closes);
		int m_word = (emphasis->contracted || emphasis->rules == RULES_AMERICAN) &&
				is_sign_before_m_word(cells, i, next, end, emphasis->contracted);
		/* Leave these signs out of the safety net's reading too. */
		if (word || m_word) {
			found.certain = 1;
		} else {
			/* A word sign that cannot be told from a print sign, while its
			   class's passage is open, still closes the passage: it is left
			   for liblouis, as a sign of no length, and the passage ends
			   with the word, rather than running on to the paragraph's end. */
			found.length = 0;
			found.word = sign == EBAE_ITALIC_WORD ? italic & open : sign == EBAE_BOLD_WORD ? bold & open : 0;
			return found.word != 0 ? found : none;
		}
	}
	if (sign == EBAE_ITALIC_PASSAGE) found.opens = italic;
	if (sign == EBAE_ITALIC_WORD) found.word = italic;
	if (sign == EBAE_BOLD_PASSAGE) found.opens = both ? bold | italic : bold;
	if (sign == EBAE_BOLD_WORD) found.word = both ? bold | italic : bold;
	return found;
}

/*
 * The length of EBAE's dash ⠤⠤ or slash ⠸⠌ at `cells[i..end)`, either of
 * which ends a word's emphasis, a sign standing after it for the word that
 * follows (EBAE 15.1a); 0 for neither.
 */
static int
dash_or_slash(const widechar *cells, int i, int end) {
	if (i + 1 >= end) return 0;
	if ((cells[i] == CELL_36 && cells[i + 1] == CELL_36) ||
			(cells[i] == CELL_456 && cells[i + 1] == CELL_34))
		return 2;
	return 0;
}

/* Whether `cell` is one of the letters a to j, EBAE's digits after its
   number sign. */
static int
is_digit_cell(widechar cell) {
	return is_one_of(cell, "abcdefghij");
}

/* The digit `cell` one dot lower, as in a denominator of British braille: ⠙ becomes ⠲. */
static widechar
lowered(widechar cell) {
	return CELL((cell - CELL_BLANK) << 1);
}

/* Whether `cell` is a lowered digit (`lowered`), as the marks ⠂ ⠆ ⠒ ⠲ ⠖ ⠶ ⠦ and ⠴ are. */
static int
is_lowered_digit(widechar cell) {
	return cell > CELL_BLANK && cell <= CELL(0x3Fu) && (cell & D1) == 0 && is_digit_cell(CELL((cell - CELL_BLANK) >> 1));
}

/*
 * The length of liblouis's sign inside a passage's last word, at
 * `cells[i..end)`: the word's sign, again, of a class in `closing`, which
 * liblouis writes before whatever of the word is not emphasized (".FIVE.1"
 * for "*one two three four five*,", and ".FI.VE" when the passage ends with
 * the "fi" of "five"), where EBAE writes nothing or the termination sign.
 * It ends the emphasis.
 * 0 for none: ⠨ is no sign where it is a decimal point (in a number, before
 * a digit, EBAE 15.8d) or begins one of contracted EBAE's ⠨⠙ "ound", ⠨⠑
 * "ance", ⠨⠎ "less", ⠨⠝ "sion", and ⠨⠞ "ount", nor before a cell where
 * liblouis does not drop it (`may_strip`): before a comma ⠂ it reads ⠨ as
 * ">", which is left, as liblouis reads it.
 */
static int
extra_closing_sign(const table_emphasis *emphasis, formtype closing, const widechar *cells, int i,
		int end, int in_number) {
	static const unsigned contractions[] = {D1 | D4 | D5, D1 | D5, D2 | D3 | D4, D1 | D3 | D4 | D5,
			D2 | D3 | D4 | D5};
	for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++) {
		int length = EMPHASIS_CLASSES[k].ebae_length;
		widechar next = i + length < end ? cells[i + length] : CELL_BLANK;
		int forms_sign = 0;
		if (emphasis->code[k] != CODE_EBAE || !(closing & emphasis->bit[k]) ||
				!has_cells(cells, i, end, EMPHASIS_CLASSES[k].ebae, length))
			continue;
		if (length == 1) {
			forms_sign = in_number && is_digit_cell(next);
			for (size_t c = 0; c < sizeof contractions / sizeof contractions[0]; c++)
				forms_sign = forms_sign || next == CELL(contractions[c]);
		}
		if (!forms_sign && may_strip(emphasis, length == 1 ? EBAE_ITALIC_WORD : EBAE_BOLD_WORD, next))
			return length;
	}
	return 0;
}

/*
 * Keeps the cells of one word, `cells[start..end)`, at `kept[count..]`, each
 * with the table's bits of the emphasis it is in at `bits[count..]`, leaving
 * out the EBAE signs it reads, and returns the new count (`read_ebae`).
 * `*passage` holds the classes whose passage is open, which a passage's sign
 * opens and the word after its closing sign ends (EBAE 15.1b; a passage of
 * several paragraphs opens again in each, 15.1i, so one left open ends with
 * its paragraph).
 *
 * A sign may stand at the word's start, after its opening punctuation; after
 * a dash or a slash; after a joined "to", "into", or "by"; and after a hyphen,
 * where liblouis writes one when the emphasis stopped before it. The word's
 * own signs mark it to its end, or to the first dash or slash (EBAE 15.1a),
 * or to the end signs: the termination sign ⠠⠄, which is kept for liblouis,
 * and liblouis's sign inside a passage's last word (`extra_closing_sign`),
 * which is left out, one for each class whose emphasis ends there. A
 * passage's emphasis goes on through every dash, slash, and punctuation
 * mark (15.1b), and past a termination sign to the next word. TextMouth's own
 * signs (`ITALIC_BEGINS`) begin and end italics wherever they stand. Whatever
 * is not a sign, such as ⠨ as a decimal point or a contraction inside a word,
 * is kept for liblouis.
 */
static int
strip_ebae_word(const table_emphasis *emphasis, const widechar *cells, int start, int end,
		formtype *passage, int *italic_words, widechar *kept, formtype *bits, int count, unsigned char *sure_signs) {
	/* The classes this word's own signs mark, and of those, the classes
	   whose passage it closes. */
	formtype word = 0;
	formtype closing = 0;
	/* Whether end signs ended the emphasis of the rest of the word, and
	   where the last of them ended, which another may follow. */
	int ended = 0;
	int ended_at = -1;
	/* Whether a sign may stand at `i`. */
	int sign_may_follow = 1;
	/* Whether double capitals, which ⠠⠄ ends too, have begun in the part
	   of the word since its last sign. */
	int capitals = 0;
	/* Whether `i` is in a number, after its number sign. */
	int in_number = 0;
	/* Whether `i` is in computer braille, between ⠸⠬ and ⠸⠱ (EBAE's
	   computer braille code indicators, liblouis's begcomp and endcomp),
	   where ⠨ is a period and no emphasis sign stands. */
	int in_computer = 0;
	int i = start;
	while (i < end) {
		int length;
		ebae_signs signs;
		if (cells[i] == ITALIC_BEGINS || cells[i] == ITALIC_ENDS) {
			formtype italic = ebae_bit(emphasis, TMB_EMPHASIS_ITALIC);
			*passage = cells[i] == ITALIC_BEGINS ? *passage | italic : *passage & ~italic;
			*italic_words = 0;
			sure_signs[i++] = 1;
			continue;
		}
		/* Computer braille, with its indicators, is kept as it is. */
		length = in_computer ? 1 : 0;
		if (i + 1 < end && cells[i] == CELL_456 && cells[i + 1] == (in_computer ? CELL_156 : CELL_346)) {
			in_computer = !in_computer;
			length = 2;
		}
		if (length > 0) {
			count = keep(kept, bits, count, cells + i, length, ended ? 0 : word | *passage);
			i += length;
			sign_may_follow = 0;
			continue;
		}
		if (sign_may_follow) {
			sign_may_follow = 0;
			while ((length = opening_punctuation(cells, i, end)) > 0) {
				count = keep(kept, bits, count, cells + i, length, *passage);
				i += length;
			}
			signs = ebae_signs_at(emphasis, cells, i, end, *passage, *italic_words);
			if (signs.opens != 0 && signs.opens == ebae_bit(emphasis, TMB_EMPHASIS_ITALIC) &&
					emphasis->rules == RULES_AMERICAN) *italic_words = 1;
			*passage |= signs.opens;
			word |= signs.word;
			closing |= signs.word & *passage;
			if (signs.certain) memset(sure_signs + i, 1, (size_t)signs.length);
			i += signs.length;
			capitals = 0;
			/* "to", "into", or "by" joined to the next word takes these
			   signs alone, and the next word may have its own. */
			if ((length = joined_word(cells, i, end)) > 0) {
				count = keep(kept, bits, count, cells + i, length, word | *passage);
				i += length;
				/* "to the" occupies one run of cells but contributes
				   two words to II §10b, even before the closing sign. */
				if (*italic_words && emphasis->contracted) (*italic_words)++;
				*passage &= ~closing;
				word = closing = 0;
				sign_may_follow = 1;
			}
			continue;
		}
		/* Double capitals may begin inside a word, as in "McDONALDs" and
		   "X-RAYs" (verifier, October 24, 2026). */
		if (i + 1 < end && cells[i] == CELL_6 && cells[i + 1] == CELL_6) capitals = 1;
		/* The termination sign (EBAE 15.6), kept for liblouis, which reads
		   it as nothing and the word's parts apart, as main read them: left
		   out, "*per*haps" joined into ⠏⠻⠓, "perhaps", and came back
		   "perhapsaps" (verifier, October 24, 2026). After double capitals
		   it ends them only: liblouis writes "*ABCs*" as ⠨⠠⠠⠁⠃⠉⠠⠄⠎, the
		   emphasis going on (review, October 24, 2026). */
		if ((!ended || i == ended_at) && (word | *passage) != 0 && i + 1 < end && cells[i] == CELL_6 &&
				cells[i + 1] == CELL_3) {
			ended = !capitals;
			count = keep(kept, bits, count, cells + i, 2, capitals ? word | *passage : 0);
			i += 2;
			ended_at = ended ? i : -1;
			capitals = 0;
			continue;
		}
		if ((!ended || i == ended_at) && closing != 0 &&
				(length = extra_closing_sign(emphasis, closing, cells, i, end, in_number)) > 0) {
			ended = 1;
			i += length;
			ended_at = i;
			continue;
		}
		/* A dash or a slash ends the word's own emphasis, and a passage's
		   if this is its last word. */
		if ((length = dash_or_slash(cells, i, end)) > 0) {
			*passage &= ~closing;
			count = keep(kept, bits, count, cells + i, length, *passage);
			i += length;
			/* The words on both sides of a dash or slash count
			   separately for the closing italic sign (II §10b). */
			if (*italic_words && counts_in_italic_passage(cells, i, end, emphasis->contracted)) (*italic_words)++;
			word = closing = 0;
			ended = in_number = 0;
			sign_may_follow = 1;
			continue;
		}
		/* A hyphen, after which liblouis begins emphasis again with a sign. */
		if (cells[i] == CELL_36) {
			count = keep(kept, bits, count, cells + i, 1, ended ? 0 : word | *passage);
			i++;
			in_number = 0;
			signs = ebae_signs_at(emphasis, cells, i, end, *passage, 0);
			if (signs.length > 0 && signs.opens == 0) {
				word |= signs.word;
				closing |= signs.word & *passage;
				ended = 0;
				if (signs.certain) memset(sure_signs + i, 1, (size_t)signs.length);
				i += signs.length;
			}
			continue;
		}
		if (cells[i] == CELL_3456)
			in_number = 1;
		else if (!is_digit_cell(cells[i]) && cells[i] != CELL_46 && cells[i] != CELL_2)
			in_number = 0;
		count = keep(kept, bits, count, cells + i, 1, ended ? 0 : word | *passage);
		i++;
	}
	*passage &= ~closing;
	return count;
}

/* Does the part before the next dash or slash contain a word? An
   isolated mark cannot supply the fourth word of a passage (II §10b).
   Count letters and digits, and in contracted braille also upper signs
   and the six lower words. */
static int
counts_in_italic_passage(const widechar *cells, int start, int end, int contracted) {
	if (contracted && is_lower_word(cells, start, end)) return 1;
	for (int i = start; i < end; i++) {
		if (dash_or_slash(cells, i, end)) break;
		if (contracted ? is_upper_sign(cells[i]) : is_letter_cell(cells[i])) return 1;
	}
	return 0;
}

/*
 * Reads EBAE's emphasis signs out of `cells[0..n)`, a paragraph or a piece
 * of one (`strip_ebae_word`): keeps every other cell in `kept`, which holds
 * n, each with the table's bits of the emphasis it is in at the same place
 * in `bits`, and returns how many it kept. A blank cell takes the emphasis
 * the words on both sides of it share, so that a passage, or words
 * emphasized one by one, reads as one stretch, as liblouis gives a passage
 * in UEB. `sure_signs`, which holds n bytes of zero, is set to 1 at each cell
 * that is surely a sign, whatever liblouis alone reads there: an italic
 * word's sign (`ebae_signs_at`), a closing indicator identified by
 * the passage, and TextMouth's own signs.
 */
static int
strip_ebae_signs(const table_emphasis *emphasis, const widechar *cells, int n, widechar *kept,
		formtype *bits, unsigned char *sure_signs) {
	formtype passage = 0;
	formtype italic = ebae_bit(emphasis, TMB_EMPHASIS_ITALIC);
	int italic_words = 0;
	formtype beside = 0;
	int have_beside = 0;
	int count = 0;
	int i = 0;
	while (i < n) {
		int end = i;
		if (cells[i] == CELL_BLANK) {
			count = keep(kept, bits, count, cells + i, 1, 0);
			i++;
			continue;
		}
		while (end < n && cells[end] != CELL_BLANK) end++;
		/* Only a real American italic opener starts this count. */
		if (italic_words && counts_in_italic_passage(cells, i, end, emphasis->contracted)) italic_words++;
		count = strip_ebae_word(emphasis, cells, i, end, &passage, &italic_words, kept, bits, count, sure_signs);
		if (!(passage & italic)) italic_words = 0;
		i = end;
	}
	/* Each blank takes the emphasis of the last cell before it that is not
	   blank, then keeps only what the first such cell after it shares. */
	for (int k = 0; k < count; k++) {
		if (kept[k] != CELL_BLANK) {
			beside = bits[k];
			have_beside = 1;
		} else {
			bits[k] = have_beside ? beside : 0;
		}
	}
	have_beside = 0;
	for (int k = count - 1; k >= 0; k--) {
		if (kept[k] != CELL_BLANK) {
			beside = bits[k];
			have_beside = 1;
		} else {
			bits[k] = have_beside ? (formtype)(bits[k] & beside) : 0;
		}
	}
	return count;
}

/* MARK: - EBAE's numbers */

/*
 * In EBAE one number sign ⠼ holds for a whole number, its marks too, so that
 * 4,500.25 is ⠼⠙⠂⠑⠚⠚⠨⠃⠑: "The effect of the number sign is not terminated
 * by commas, colons, hyphens, fraction signs, and decimals" (BANA, English
 * Braille, American Edition, 1994, Rule VII.28.a; the Library of Congress's
 * Instruction Manual for Braille Transcribing, 2009, 2.6a, adds the slash).
 * liblouis 3.39.0 writes numbers so, but reads the digits after a mark as
 * the letters those cells also are: "4,ejj.be" (B147, December 21, 2026).
 *
 * So the cells are rewritten before liblouis reads them (`sign_numbers`):
 * the number sign stands again before the digits after each mark, where
 * liblouis reads digits. It would lose most marks before that sign, so they
 * become cells of TextMouth's own, a mark's dots with dots 7 and 8, which
 * six-dot braille never has. liblouis writes a cell its table lacks as its
 * dots, "\278/" for ⣂, and once it has read the record the mark takes that
 * notation's place (`place_own_cells`).
 */

/* TextMouth's own cells: the dots of each besides 7 and 8, and its print. */
static const struct {
	unsigned dots;
	widechar print;
} OWN_CELLS[] = {
		{D2, ','},
		{D2 | D5, ':'},
		{D4 | D6, '.'},
		{D3 | D4, '/'},
		/* Symbols that braille writes as letters (`symbol_beside_number`,
		   `is_lone_symbol`). */
		{D1 | D2 | D3, 0x00A3},           /* £ */
		{D1 | D5, 0x20AC},                /* € */
		{D1 | D4, 0x00A2},                /* ¢ */
		{D1 | D3 | D4 | D5 | D6, 0x00A5}, /* ¥ */
		{D3 | D5, '"'},
		{D2 | D3 | D4, 0xA7},             /* § */
		{D1 | D2 | D3 | D4 | D6, 0xB6},   /* ¶ */
		/* Signs that only British braille has (APP_CELLS). */
		{D1 | D3 | D4 | D6, 0xD7},        /* × */
		{D1 | D4 | D5, 0xF7},             /* ÷ */
		{D1 | D2 | D3 | D4, '+'},
		{D1 | D2 | D3 | D4 | D5, '='},
		{D1 | D3 | D4, 0x2212},           /* the minus sign */
		/* RAISES and LOWERS, by the first figure of each: they print nothing themselves (`place_own_cells`). */
		{D1 | D2 | D3 | D5, FIRST_RAISED},
		{D2 | D4 | D5 | D6, FIRST_LOWERED},
		/* Marks inside a word (`mark_inside_word`): the two brackets, one
		   cell in EBAE, and $, a full stop's, have braille ASCII's. */
		{D1 | D2 | D4 | D6, '$'},
		{D1 | D2 | D3 | D5 | D6, '('},
		{D2 | D3 | D4 | D5 | D6, ')'},
		{D2 | D3, ';'},
		{D2 | D5 | D6, '.'},
		{D2 | D3 | D5, '!'},
		{D2 | D3 | D6, '?'},
		{D3 | D5 | D6, '"'},
		{D3 | D6, '-'},
		/* The second signs of marks in computer braille (`write_computer_braille`). */
		{D4, '`'},
		{D2 | D4 | D6, '{'},
		{D1 | D2 | D5 | D6, '|'},
		{D1 | D2 | D4 | D5 | D6, '}'},
		{D4 | D5, '~'},
		/* A single quotation mark beside an ellipsis (`sign_ellipsis`). */
		{D6, '\''},
		/* No print: a gap between letters and the number sign after them,
		   and the signs of italics, should any reach liblouis. */
		{0, 0},
		{D4 | D5 | D6, 0},
		{D3, 0},
		{D5, PARTS_WORDS},
};

/* Whether `cells[i]`, when it is before `end`, is a digit. */
static int
is_digit_at(const widechar *cells, int i, int end) {
	return i < end && is_digit_cell(cells[i]);
}

/* Whether a number begins at `cells[i]`: ⠼, and a digit, a decimal point and a digit, or an apostrophe for the digits
   left out and two digits, "Sept.'93" ⠠⠎⠑⠏⠞⠲⠼⠄⠊⠉ (the manual, 3.2b), which one letter after "ble" is not, "table's". */
static int
is_number_at(const widechar *cells, int i, int end) {
	int has_mark = i + 1 < end && (cells[i + 1] == CELL_46 || (cells[i + 1] == CELL_3 && is_digit_at(cells, i + 3, end)));
	return i + 1 < end && cells[i] == CELL_3456 && is_digit_at(cells, i + 1 + has_mark, end);
}

/*
 * Whether the number before `cells[i]` goes on through the mark there to
 * another digit: a comma ⠂, a colon ⠒, a decimal point ⠨, or the line of a
 * fraction ⠌ (1/2 is ⠼⠁⠌⠃, Rule VII.28.c). With no digit after it, ⠌ is the
 * "st" of "1st", and the others are marks after the number.
 */
static int
is_number_mark(const widechar *cells, int i, int end) {
	return i < end && (cells[i] == CELL_2 || cells[i] == CELL_25 || cells[i] == CELL_46 || cells[i] == CELL_34) &&
			is_digit_at(cells, i + 1, end);
}

/*
 * The length of the hyphen ⠤ or the slash ⠸⠌ at `cells[i]`; 0 for neither.
 * They don't end a number either (the manual, 12.3b and 14.2b), but a word may
 * follow them too: "40-acre", "$20/hour". `reads_as_number` tells which.
 */
static int
joint_length(const widechar *cells, int i, int end) {
	if (i < end && cells[i] == CELL_36) return 1;
	return i + 1 < end && cells[i] == CELL_456 && cells[i + 1] == CELL_34 ? 2 : 0;
}

/*
 * Whether `cells[i..stop)`, after the digits `cells[first..i)`, are the
 * ending of the ordinal those digits make, "21st", "2nd", "3rd", or "6th"
 * (Rule VII.29), and then only marks that may end a word. One or two digits
 * count, with the ending that fits them, so that "5-bath" (⠼⠑⠤⠃⠁⠹) is not
 * read as "5-21th".
 */
static int
ends_ordinal(const widechar *cells, int first, int i, int stop) {
	int teen = i - first == 2 && cells[first] == letter_cell('a');
	const char *ending = "th";
	widechar sign = CELL_1456;
	if (!teen && cells[i - 1] == letter_cell('a')) {
		ending = "st";
		sign = CELL_34;
	} else if (!teen && cells[i - 1] == letter_cell('b')) {
		ending = "nd";
		sign = 0;
	} else if (!teen && cells[i - 1] == letter_cell('c')) {
		ending = "rd";
		sign = 0;
	}
	if (i - first > 2 || i >= stop) return 0;
	/* "st" and "th" are one cell each in contracted EBAE, and in liblouis's
	   uncontracted EBAE after a number. */
	if (sign != 0 && cells[i] == sign) return only_trailing_marks(cells, i + 1, stop);
	return i + 2 <= stop && spells(cells, i, i + 2, ending) && only_trailing_marks(cells, i + 2, stop);
}

/*
 * Whether a symbol that is written after a number begins at `cells[i]`, and
 * ends the word `cells[..stop)`: % ⠈⠒⠏, ¢ ⠈⠉, or the sign " of inches ⠈⠔ (the
 * manual, 13.1b). € ⠈⠑ is not among them, since it is also the é of "café",
 * whose other letters could all be digits.
 */
static int
ends_in_symbol(const widechar *cells, int i, int stop) {
	if (i + 1 >= stop || cells[i] != CELL_4) return 0;
	return cells[i + 1] == CELL_25 ||
			((cells[i + 1] == letter_cell('c') || cells[i + 1] == CELL_35) && only_trailing_marks(cells, i + 2, stop));
}

/*
 * Whether `cells[i..end)` are a number and not a word, where no number sign
 * says so: after a number's hyphen or slash (`joint_length`), "1960-62"
 * (⠼⠁⠊⠋⠚⠤⠋⠃) and not "40-acre" (⠼⠙⠚⠤⠁⠉⠗⠑), and after a ⠼ that may be "ble"
 * (`is_number_after_letters`). A word whose letters could all be read as
 * digits has a letter sign before it (Rule II.12.a(1); the manual, 12.3c), so
 * they are a number when only digits stand before a mark, a letter sign
 * ("1960-70s"), a symbol ("5-10%", `ends_in_symbol`), an ordinal's ending, or
 * the word's end, and with a mark inside them (`is_number_mark`) before all but a
 * letter or a contraction: "10-1/2*", but "3-festival" is no "3-65/9val".
 * liblouis writes no letter sign there, and two kinds of word are still told
 * apart without it: "a" between two hyphens ("5-a-day"), and contracted EBAE's
 * "ea", the comma's cell ("40-head" is ⠼⠙⠚⠤⠓⠂⠙), so that a comma there needs
 * exactly three digits after it.
 */
static int
reads_as_number(const widechar *cells, int i, int end, int contracted) {
	int stop = i;
	int has_mark = 0;
	while (stop < end && joint_length(cells, stop, end) == 0) stop++;
	for (;;) {
		int first = i;
		while (is_digit_at(cells, i, end)) i++;
		if (i == first) return 0;
		if (i - first == 1 && cells[first] == CELL_A && cells[first - 1] == CELL_36 &&
				stop + 1 < end && cells[i] == CELL_36)
			return cells[stop + 1] == CELL_36 || cells[stop + 1] == CELL_3456 || is_digit_at(cells, stop + 1, end);
		if (only_trailing_marks(cells, i, stop) || cells[i] == CELL_56 || cells[i] == CELL_3) return 1;
		if (contracted && cells[i] == CELL_2) {
			int group = i + 1;
			while (is_digit_at(cells, group, end)) group++;
			return group - i - 1 == 3;
		}
		if (!is_number_mark(cells, i, end))
			return (has_mark && !is_upper_sign(cells[i])) || ends_ordinal(cells, first, i, stop) ||
					ends_in_symbol(cells, i, stop);
		has_mark = 1;
		i++;
	}
}

/*
 * Whether the fraction of a mixed number is at `cells[i]`, after the hyphen that joins it
 * to its whole number and has no number sign after it, "2½" ⠼⠃⠤⠁⠌⠃ (Rule VII.28.d(1)).
 * Its denominator is one that print has there, for liblouis writes "1960-61/62" so too.
 */
static int
is_mixed_fraction(const widechar *cells, int i, int end) {
	/* 2 to 9, 10, 12, 16, 32, and 64. */
	static const char *const denominators[] = {"b", "c", "d", "e", "f", "g", "h", "i", "aj", "ab", "af", "cb", "fd"};
	int stop;
	while (is_digit_at(cells, i, end)) i++;
	if (i >= end || cells[i] != CELL_34) return 0;
	for (stop = i + 1; is_digit_at(cells, stop, end); stop++) {}
	return spells_one_of(cells, i + 1, stop, denominators, sizeof denominators / sizeof denominators[0]);
}

/*
 * Writes the number whose sign ⠼ is at `cells[i]`, with a digit or a decimal
 * point after it, as liblouis reads it right (the comment above), and
 * returns the cell after the number.
 */
static int
put_number(const widechar *cells, int i, int end, int contracted, cell_list *out) {
	/* Whether the number so far is digits alone. */
	int is_whole = 1;
	/* The sign, and the point of ".5" (⠼⠨⠑) or the apostrophe of "'93" (⠼⠄⠊⠉), which liblouis reads right. */
	put_cell(out, cells[i++]);
	if (cells[i] == CELL_46 || cells[i] == CELL_3) put_cell(out, cells[i++]);
	for (;;) {
		int joint;
		while (is_digit_at(cells, i, end)) put_cell(out, cells[i++]);
		joint = joint_length(cells, i, end);
		if (joint > 0 && reads_as_number(cells, i + joint, end, contracted)) {
			/* liblouis reads a hyphen and a slash right before a sign. */
			if (is_whole && joint == 1 && is_mixed_fraction(cells, i + joint, end)) put_cell(out, CELL_BLANK);
			else put_cells(out, cells, i, i + joint);
			i += joint;
		} else if (is_number_mark(cells, i, end)) {
			put_cell(out, cells[i++] | OWN_DOTS);
		} else {
			break;
		}
		is_whole = 0;
		put_cell(out, CELL_3456);
	}
	/* The point before a letter, "5.b" ⠼⠑⠨⠰⠃ (the manual, 17.5a), and the
	   one-cell stroke before another number sign, "09/52" ⠼⠚⠊⠌⠼⠑⠃ (Rule
	   VII.28.e), would be lost too. */
	if (i + 1 < end && ((cells[i] == CELL_46 && cells[i + 1] == CELL_56) || (cells[i] == CELL_34 && cells[i + 1] == CELL_3456)))
		put_cell(out, cells[i++] | OWN_DOTS);
	/* A gap, with the blank that goes with it, before a dash and a letter from a to j, which liblouis takes for more of the
	   number: "1883--a letter" read "1883–a letter". */
	if (i + 2 < end && cells[i] == CELL_36 && cells[i + 1] == CELL_36 && is_digit_at(cells, i + 2, end)) {
		put_cell(out, OWN_DOTS);
		put_cell(out, CELL_BLANK);
	}
	return i;
}

/* What `sign_numbers` has seen of a word since it began, or since its last
   hyphen, slash, "[", or number. */
typedef struct {
	int letters;     /* letters and contractions */
	int consonants;  /* those of them that are single consonants */
	int capital;     /* whether one capital sign stands before the last of them */
	int letter_sign; /* whether a letter sign ⠰ stands before the first */
} word_part;

/* Adds `cells[i]`, in the word that begins at `cells[start]`, to `part`. A cell
   with upper dots that is no letter is a contraction, or in uncontracted EBAE
   a sign, such as the ⠹ that begins liblouis's "½". */
static void
add_to_part(word_part *part, const widechar *cells, int start, int i, int contracted) {
	widechar before = i > start ? cells[i - 1] : CELL_BLANK;
	if (cells[i] == CELL_36 || (cells[i] == CELL_34 && before == CELL_456) ||
			(cells[i] == CELL_2356 && before == CELL_6)) {
		memset(part, 0, sizeof *part);
	} else if (cells[i] == CELL_56 && part->letters == 0) {
		part->letter_sign = 1;
	} else if ((contracted ? is_upper_sign(cells[i]) : is_letter_cell(cells[i])) &&
			(before != CELL_4 || (part->letter_sign && is_letter_cell(cells[i])))) {
		/* A cell after ⠈ is part of a sign, such as liblouis's "+" ⠈⠬,
		   unless a letter sign identifies an accented letter. */
		int is_vowel = is_one_of(cells[i], "aeiouy");
		part->letters++;
		part->consonants += is_letter_cell(cells[i]) && !is_vowel;
		part->capital = before == CELL_6 && !(i - 1 > start && cells[i - 2] == CELL_6);
	}
}

/*
 * Whether the ⠼ at `cells[i]`, after the letters of `part` and before digits,
 * is a number sign ("T19", ⠠⠞⠼⠁⠊; the manual, 12.3d) and not contracted
 * EBAE's "ble" ("tabled", ⠞⠁⠼⠙). It is after a letter sign, where nothing
 * is contracted; after consonants alone, which no word has before "ble"; and
 * when a number and nothing else follows. Of 23,336 words with "ble" (the
 * Mac's word lists, December 21, 2026), all but the name "Gibleh" have other
 * cells there than digits, or end in "bled", "bledness", or "blebee", so ⠙
 * and ⠃⠑⠑ are a number after one capital letter ("A4") and a word after others.
 */
static int
is_number_after_letters(const word_part *part, const widechar *cells, int i, int end) {
	int first = i + 1;
	int stop = first;
	if (part->letter_sign || part->letters == part->consonants) return 1;
	while (is_digit_at(cells, stop, end)) stop++;
	/* Another number after it, as in the page "a6-12" ⠁⠼⠋⠼⠁⠃, which has no hyphen
	   (BANA, Braille Formats, 2011, 1.12.1). */
	if (stop > first && is_number_at(cells, stop, end)) return 1;
	/* Letters after a number have a letter sign or a capital sign, and ⠰⠎
	   after "bled" is "ness". */
	if (stop + 1 < end && is_upper_sign(cells[stop + 1]) &&
			(cells[stop] == CELL_6 || (cells[stop] == CELL_56 && cells[stop + 1] != letter_cell('s'))))
		return 1;
	if (stop > first && !reads_as_number(cells, first, end, 1)) return 0;
	if (part->letters == 1 && part->capital) return 1;
	/* "able4/5" is a number, and "enabled/easy" is not. */
	if (joint_length(cells, stop, end) == 2 && reads_as_number(cells, stop + 2, end, 1)) return 1;
	return is_number_mark(cells, stop, end) || !(spells(cells, first, stop, "d") || spells(cells, first, stop, "bee"));
}

/*
 * The print symbol at `cells[i]` that belongs to the number beside it, as a
 * cell of TextMouth's own, with how many cells it takes in `*length`; 0 for
 * none. Before a number £ is ⠇ (and ⠈⠇ in British braille, 2004, 7.5.10), and
 * € ⠈⠑ and ¥ ⠈⠽ stand before or after one, ¢ ⠈⠉ and the sign " of inches ⠈⠔
 * after it (`after_number`; the manual, 13.1b and 14.4b). $ is ⠲, which
 * liblouis reads right. § is ⠎⠄, "s'", before a number of either kind, "§§ 12" and "see §VII", and ¶ ⠏⠜, "par", right
 * before one (13.1a and b; British 2.6): "par 3" is golf's. `n` is the end of the text that the word ends in.
 */
static widechar
symbol_beside_number(const widechar *cells, int i, int end, int n, int after_number, int *length) {
	static const widechar section[] = {CELL(D2 | D3 | D4), CELL_3};
	static const widechar paragraph[] = {CELL(D1 | D2 | D3 | D4), CELL_345};
	int has_dot_4 = cells[i] == CELL_4;
	int last = i + has_dot_4;
	widechar cell = last < end ? cells[last] : CELL_BLANK;
	int is_pound = cell == letter_cell('l');
	int is_money = has_dot_4 && (is_pound || cell == letter_cell('e') || cell == letter_cell('c') || cell == letter_cell('y'));
	int is_before = (is_pound || is_money) && is_number_at(cells, last + 1, end);
	int number = i;
	int is_after = after_number && (is_money || (has_dot_4 && cell == CELL_35)) &&
			!(last + 1 < end && is_upper_sign(cells[last + 1]));
	/* An explicit letter sign makes ⠈ an accent even beside a
	   number. Compare ".aç1" with ".a¢1", as in is_lone_symbol. */
	if (is_money && i > 0 && cells[i - 1] == CELL_56) return 0;
	while (has_cells(cells, number, end, section, 2)) number += 2;
	if (number > i) {
		int is_roman = number + 2 < end && cells[number] == CELL_6 && cells[number + 1] == CELL_6;
		if (number == end && number < n) number++;
		if (!is_roman && !is_number_at(cells, number, n)) return 0;
		*length = 2;
		return cells[i] | OWN_DOTS;
	}
	if (has_cells(cells, i, end, paragraph, 2) && is_number_at(cells, i + 2, end)) {
		*length = 2;
		return CELL_AND | OWN_DOTS;
	}
	if (!is_before && !is_after) return 0;
	*length = last + 1 - i;
	return cell | OWN_DOTS;
}

/*
 * Whether a sign of money that stands alone is at `cells[i]`, after the
 * letters of `part`: £ ⠈⠇, "the £ fell" (the manual, 13.1e), ¢ ⠈⠉, or ¥ ⠈⠽
 * (13.1b). Beside other letters ⠈ is the accent of the one after it, as in
 * "Paweł" ⠠⠏⠁⠺⠑⠈⠇, but not after an abbreviation in capitals, "US£" ⠠⠠⠥⠎⠈⠇.
 * € is left out, since it is also the "è" that stands alone in Italian.
 */
static int
is_lone_symbol(const word_part *part, const widechar *cells, int start, int i, int end) {
	int is_symbol = i + 1 < end && cells[i] == CELL_4 &&
			(cells[i + 1] == letter_cell('l') || cells[i + 1] == letter_cell('c') || cells[i + 1] == letter_cell('y'));
	int is_capital = i > start && (cells[i - 1] == CELL_6 || cells[i - 1] == CELL_56);
	int in_capitals = i - start > 2 && cells[start] == CELL_6 && cells[start + 1] == CELL_6;
	return is_symbol && !is_capital && (part->letters == 0 || in_capitals) && (i + 2 == end || is_trailing_mark(cells[i + 2]));
}

/* What `sign_numbers` has seen of the numbers in a word: where the last one
   ended, or -1, and the marks after it, or after letters, and whether a round
   bracket is open, 2 for one beside a number, and a square one. */
typedef struct {
	int number_end;
	int marks_end;
	int bracket;
	int square;
} word_numbers;

/*
 * Whether the bracket ⠶ at `cells[i]`, after the cell `before`, is a square
 * one, ⠠⠶ or ⠶⠄ as in "[12]" ⠠⠶⠼⠁⠃⠶⠄, or liblouis's own "{" ⠰⠶, which
 * liblouis reads right beside a number too; `numbers` keeps whether one is
 * open. ⠶ is a round bracket before the three dots of an ellipsis, before an
 * apostrophe where only a round one is open in the word, and before an
 * apostrophe and a number, "('60s)".
 */
static int
is_square_bracket(const widechar *cells, int i, int end, widechar before, word_numbers *numbers) {
	int dots = i + 1;
	if (before == CELL_6) numbers->square = 1;
	if (before == CELL_6 || before == CELL_56) return 1;
	while (dots < end && cells[dots] == CELL_3) dots++;
	if (dots == i + 1 || dots == i + 4 || is_number_at(cells, dots, end)) return 0;
	if (numbers->bracket && !numbers->square) return 0;
	numbers->square = 0;
	return 1;
}

/*
 * Whether the bracket ⠶ at `cells[i]`, after a number and with none open in
 * its word, closes one that an earlier word opened, as in "(in 1847)--the"
 * ⠶⠔ ⠼⠁⠓⠙⠛⠶⠤⠤⠮. A mark, a slash ⠸⠌, or an asterisk ⠔⠔ follows such a bracket;
 * a letter, a number, or a sign before them follows one that opens, "3(b)".
 * "5(before)" ⠼⠑⠶⠆⠋⠶ opens too, though "be" is a semicolon's cell, and so does
 * "5("a")": letters follow that cell, and then the bracket's pair, or ⠦ is an
 * opening quotation mark.
 */
static int
closes_earlier_bracket(const widechar *cells, int i, int end) {
	int k = i + 2;
	if (k >= end) return 1;
	if (cells[i + 1] == CELL_35) return cells[k] == CELL_35;
	if (cells[i + 1] == CELL_456) return cells[k] == CELL_34;
	if (!is_trailing_mark(cells[i + 1])) return 0;
	if (cells[i + 1] == CELL_236) return is_trailing_mark(cells[k]);
	while (k < end && is_upper_sign(cells[k])) k++;
	return k == i + 2 || k == end || cells[k] != CELL_2356;
}

/*
 * Whether a round bracket ⠶ (`closing`), or a quotation mark ⠦ that ⠴ closes, is
 * open at a word's edge, looking from `cells[i]` by `step` through the other words
 * of `cells[0..n)`: back (-1), whether they open one more than they close, and
 * forward (1), whether they close one more than they open. Only a mark that begins
 * or ends its word, other marks aside, counts, and a dash or a slash parts two words:
 * a ⠶ between letters is "gg" or half of a pair, and one with only marks beside it is
 * "were".
 */
static int
is_pair_open(const widechar *cells, int i, int step, int n, widechar closing) {
	widechar opening = closing == CELL_356 ? CELL_236 : closing;
	int depth = 0;
	for (; i >= 0 && i < n && depth <= 0; i += step) {
		int first = i;
		int last = i;
		int begins, ends;
		if (cells[i] != opening && cells[i] != closing) continue;
		/* "[" ⠠⠶ and "]" ⠶⠄ are no round brackets, nor ⠠⠦ and ⠴⠄ double quotation marks. */
		if ((i > 0 && cells[i - 1] == CELL_6) || (i + 1 < n && cells[i + 1] == CELL_3)) continue;
		while (first > 0 && is_leading_mark(cells[first - 1]) && !(first > 1 && dash_or_slash(cells, first - 2, n))) first--;
		while (last + 1 < n && is_trailing_mark(cells[last + 1]) && !dash_or_slash(cells, last + 1, n)) last++;
		begins = first == 0 || cells[first - 1] == CELL_BLANK || (first > 1 && dash_or_slash(cells, first - 2, n));
		ends = last + 1 == n || cells[last + 1] == CELL_BLANK || dash_or_slash(cells, last + 1, n);
		if (begins != ends && cells[i] == (begins ? opening : closing)) depth += begins == (step < 0) ? 1 : -1;
	}
	return depth > 0;
}

/*
 * Whether the ⠶ at `cells[i]`, after letters of the word `cells[start..end)` of
 * `cells[0..n)`, is a round bracket in contracted EBAE and not "gg" ("eggs"
 * ⠑⠶⠎), as in "u(ni)form" ⠥⠶⠝⠊⠶⠿⠍ (Rule I.3.a) and "letter(s)" ⠇⠗⠶⠎⠶. `open`
 * says that one is open in the word, 2 for one beside letters or a number. The
 * word, or its part up to a hyphen, has to close it, or one that an earlier
 * word opened, unless something after it does. So a ⠶ opens a bracket when one
 * more follows it than have to be closed, and closes one when none is left over
 * for it: "(two eggs)", "(eggs and ham)", and "wiggle-waggle" keep their "gg",
 * and "(un)happy" has a bracket.
 */
static int
is_bracket_among_letters(const widechar *cells, int start, int i, int end, int n, int open) {
	int later = 0;
	int after_hyphen = 0;
	int is_closed_later = 0;
	int closing;
	for (int k = i + 1; k < end; k++) {
		after_hyphen |= cells[k] == CELL_36;
		if (cells[k] != CELL_2356 || cells[k - 1] == CELL_6 || (k + 1 < end && cells[k + 1] == CELL_3)) continue;
		if (after_hyphen)
			is_closed_later = 1;
		else
			later++;
	}
	if (later > 2 || (open == 1 && later > 0)) return 0;
	closing = !is_closed_later && (open == 1 || is_pair_open(cells, start - 1, -1, n, CELL_2356)) &&
			!is_pair_open(cells, end, 1, n, CELL_2356);
	if (open == 1) return closing;
	return later == (open == 2 ? closing : 1 + closing);
}

/*
 * Whether the ⠆ at `cells[i]` is the semicolon of ");" ⠶⠆, in the word that
 * begins at `cells[start]`. liblouis reads the two cells as "}", a sign of its
 * own that EBAE lacks, and writes "{" ⠰⠶, so they are one only after that. A
 * bracket that opens a word has "be" after it, "(because" ⠶⠆⠉
 * (`spell_be_after_bracket`).
 */
static int
is_semicolon_after_bracket(const widechar *cells, int start, int i) {
	if (cells[i] != CELL_23 || i == start || cells[i - 1] != CELL_2356 || opens_word(cells, start, i - 1)) return 0;
	/* The nearest of the two signs before says whether a brace is open. */
	for (int k = i - 2; k > 0; k--)
		if (cells[k] == CELL_2356 && (cells[k - 1] == CELL_56 || cells[k + 1] == CELL_23)) return cells[k - 1] != CELL_56;
	return 1;
}

/*
 * Whether ⠲ between the letters `first` and `last`, before a full stop, is
 * "dd" and not a full stop too: "adds.", "odds.", and "eddy." are words, and
 * so are names such as "Edda", "Iddo", and "Addu", with a `capital`.
 */
static int
is_word_with_dd(widechar first, widechar last, int capital) {
	if (last == letter_cell('s')) return first == letter_cell('a') || first == letter_cell('o');
	return last == letter_cell('y') ||
			(capital && (last == letter_cell('a') || last == letter_cell('o') || last == letter_cell('u')));
}

/*
 * Whether the ⠲ at `cells[i]`, after the letters of `part` and with more of
 * the word `cells[start..end)` after it, is a full stop in contracted EBAE and
 * not "dd" ("address", ⠁⠲⠗⠑⠎⠎). "dd" stands only between letters, never beside a
 * sign (the manual, 8.2a), so it is a full stop
 * - before a capital sign or an apostrophe: "Ph.D." ⠠⠏⠓⠲⠠⠙⠲, "M.P.'s";
 * - after consonants alone, which no word has before "dd": "sq.ft.";
 * - in initials: after one letter that follows another full stop (`marks_end`)
 *   or comes before a letter with its own, "a.m." ⠁⠲⠍⠲ (`is_word_with_dd`).
 */
static int
is_full_stop(const word_part *part, const widechar *cells, int start, int i, int end, int marks_end) {
	widechar next = cells[i + 1];
	widechar after = i + 2 < end ? cells[i + 2] : CELL_BLANK;
	int k = i + 3;
	/* liblouis would read "3tents" for the "con" of "List.Contents" after a cell
	   of our own, and reads the full stop right after a contraction. */
	if (next == CELL_6) return is_upper_sign(after) || after == CELL_6;
	if (next == CELL_3) return 1;
	/* "winddog" ⠺⠔⠲⠕⠛ has ⠔ "in" before "dd", a contraction with no upper dots. */
	if (part->letters == part->consonants && is_letter_cell(cells[i - 1])) return 1;
	if (part->letters != 1) return 0;
	if (i - 1 == marks_end && cells[i - 2] == CELL_256) return 1;
	if (!is_letter_cell(next) || after != CELL_256) return 0;
	/* More letters after the second full stop, as in "a.s.a.p.", are more initials. */
	while (k < end && is_trailing_mark(cells[k]) && cells[k] != CELL_36) k++;
	if (k < end && cells[k] != CELL_36) return 1;
	return !is_word_with_dd(cells[i - 1], next, i - 2 >= start && cells[i - 2] == CELL_6);
}

/*
 * Whether the word after the one that ends at `cells[end]` in `cells[0..n)` is capitalized
 * and one that begins a sentence and never follows "his": "He" does, and "Majesty" doesn't.
 */
static int
next_word_begins_a_sentence(const widechar *cells, int end, int n) {
	/* "He", "She", "It", "We", "You", "They", "The", "This", "That", "But", "And", "Not", "No", "Yes", "What", "Why",
	   "How", "Who", "When", "Where", "There", "So", "As", "Do", "Will", "Can", "Oh", "Well", "My", "If", as liblouis writes them. */
	static const char *const words[] = {"he", "%e", "x", "we", "y", "!y", "!", "?", "t", "b", "&", "n", "no", "yes", ":at", ":y",
			"h[", ":o", ":5", "\":", "\"!", "s", "z", "d", "w", "c", "oh", "well", "my", "if", "i"};
	int first = word_after(cells, end, n);
	int stop;
	if (first >= n || cells[first] != CELL_6) return 0;
	stop = ++first;
	/* Up to a mark or an apostrophe: "No," and "I'm". */
	while (stop < n && cells[stop] != CELL_BLANK && !is_trailing_mark(cells[stop])) stop++;
	return spells_one_of(cells, first, stop, words, sizeof words / sizeof words[0]);
}

/*
 * Whether the lower sign at `cells[i]`, alone after a dash, is a mark in contracted
 * EBAE, where it also is "were", "was", "his", or "be". A book writes no such word
 * beside a dash (the manual, 7.2a), but liblouis does where print has blanks around
 * the dash, "it – was" ⠭⠤⠤⠴. So a closing mark needs an open one before it, "But
 * I--"", and a question mark or a semicolon the end of the paragraph `cells[0..n)`; or
 * a question mark a word after it that begins a sentence: "a space is necessary after a
 * dash if it ends an incomplete sentence" (EBAE I.6), "What did you--? He", but "the
 * King -- his Majesty".
 */
static int
is_mark_after_dash(const widechar *cells, int i, int n) {
	widechar mark = cells[i];
	if (mark == CELL_2356 || mark == CELL_356)
		return is_pair_open(cells, i - 1, -1, n, mark) && !is_pair_open(cells, i + 1, 1, n, mark);
	if (mark == CELL_236 && next_word_begins_a_sentence(cells, i + 1, n)) return 1;
	return (mark != CELL_236 && mark != CELL_23) || i + 1 == n;
}

/*
 * Whether liblouis misreads the mark at `cells[i]`, one of those that end the word
 * `cells[start..end)` of `cells[0..n)`:
 * - after a dash (`is_mark_after_dash`): ⠴ was "was" in "But I--"", and ⠶ "were", or
 *   "(" in uncontracted EBAE;
 * - ⠖ and ⠴ between two others, though "to" and "by" never come before a mark
 *   (8.1c): "mouse!")" was "mouse!by (".
 */
static int
is_misread_at_end(const widechar *cells, int start, int i, int end, int n, int contracted) {
	widechar mark = cells[i];
	widechar next = i + 1 < end ? cells[i + 1] : CELL_BLANK;
	int first = i;
	if (!is_trailing_mark(mark) || mark == CELL_3 || mark == CELL_36 || mark == ITALIC_ENDS) return 0;
	/* liblouis reads ⠶⠄ as "]" and ⠴⠄ as a closing "'". */
	if (next == CELL_3 && (mark == CELL_2356 || mark == CELL_356)) return 0;
	while (first > start && is_trailing_mark(cells[first - 1]) && cells[first - 1] != CELL_36) first--;
	if (first - start > 1 && cells[first - 1] == CELL_36 && cells[first - 2] == CELL_36)
		return !contracted || first < i || i + 1 < end || is_mark_after_dash(cells, i, n);
	return first < i && is_trailing_mark(next) && (mark == CELL_235 || mark == CELL_356);
}

/*
 * Whether the ⠒ or ⠦ at `cells[i]`, in the word `cells[start..end)` of contracted EBAE, is the mark of
 * two words with no space between, "yes:no" and "yes?no", which liblouis read as "yesccno" and
 * "yes8no": "cc" comes after a vowel alone, and ⠦ is no contraction. Nothing but letters, "ea",
 * "bb", "cc", and "dd" is on either side, and marks around the whole, but no ⠴ that would end a
 * quotation which ⠦ began. The ⠒ of "¾" in Nemeth code, ⠹⠒⠌⠲⠼, is a digit; TextMouth 0.6.12 wrote it so.
 */
static int
is_mark_between_words(const widechar *cells, int start, int i, int end) {
	static const widechar three_quarters[] = {CELL_1456, CELL_25, CELL_34, CELL_256, CELL_3456};
	int k = i - 1;
	if (has_cells(cells, k, end, three_quarters, sizeof three_quarters / sizeof three_quarters[0])) return 0;
	if (cells[i] != CELL_236 && (cells[i] != CELL_25 || is_one_of(cells[k], "aeiou"))) return 0;
	while (k >= start && (is_upper_sign(cells[k]) || cells[k] == CELL_6)) k--;
	while (k >= start && is_leading_mark(cells[k])) k--;
	if (k >= start) return 0;
	for (k = i + 1; k < end; k++)
		if (cells[i] == CELL_236 && cells[k] == CELL_356) return 0;
	for (k = i + 1; k < end && !only_trailing_marks(cells, k, end); k++)
		if (!is_upper_sign(cells[k]) && cells[k] != CELL_6 && !is_one_of(cells[k], "1234")) return 0;
	return 1;
}

/*
 * Whether ⠤ at `cells[i]` is the hyphen before a name, "-John" ⠤⠠⠚⠕⠓⠝, and not "com", which no capital sign follows but the one
 * that `repeat_capitals` puts in "BY COMPANY" ⠠⠠⠴⠤⠏⠁⠝⠽, and never after a dash, "NOW---JOHN". The second ⠤ of a dash is none, and
 * ⠤⠠⠤⠑, "-Come" as TextMouth 0.6.12 wrote it, is read right.
 */
static int
is_hyphen_before_capital(const widechar *cells, int start, int i, int end) {
	int dash = i;
	int letter = i + 1;
	while (dash > start && cells[dash - 1] == CELL_36) dash--;
	while (letter < end && cells[letter] == CELL_6) letter++;
	if (letter == i + 1 || letter == end || cells[letter] == CELL_36 || (i - dash) % 2 != 0 || !opens_word(cells, start, i)) return 0;
	for (int k = start; dash == i && k + 1 < i; k++)
		if (cells[k] == CELL_6 && cells[k + 1] == CELL_6) return 0;
	return 1;
}

/*
 * The mark at `cells[i]`, inside the word `cells[start..end)` of `cells[0..n)`,
 * as a cell of TextMouth's own, where liblouis would read the digit or the
 * letters that the mark's cell also is; 0 for any other cell. `part` holds the
 * letters before it.
 * - A mark after a number with more of the word after it, a lowered digit, as
 *   in "1910?-17" and "9.1.a" (17.5a). liblouis reads a word's last marks right,
 *   but for a few (`is_misread_at_end`).
 * - A mark between letters, the same, in uncontracted EBAE and after a letter
 *   sign, where nothing is contracted: "x,y" ⠰⠭⠂⠽, "5a.m." ⠼⠑⠰⠁⠲⠍⠲ (13.2).
 *   Elsewhere it is "ea", "bb", "cc", or "ff", but for those before a hyphen,
 *   ""yes"-man", the full stop: "p.12" (17.5a), and `is_full_stop`, and
 *   `is_mark_between_words`.
 * - A full stop that begins a word, before a capital sign, ".NET" ⠲⠠⠠⠝⠑⠞, which
 *   liblouis read as "dis", and in uncontracted EBAE as "$".
 * - A semicolon after a round bracket (`is_semicolon_after_bracket`).
 * - A round bracket ⠶, a 7 or "gg", beside a number, as in "47(1)" ⠼⠙⠛⠶⠼⠁⠶ and
 *   "H(2)O" (the manual, 14.6 and 17.5a), and beside letters, "word(s)", in
 *   contracted EBAE beside a hyphen and where `is_bracket_among_letters` says
 *   so; but for the one that begins a word.
 * - A hyphen ⠤ that begins a number, "com" before "ble", "-5", or a name, "-John"; one after a
 *   mark, since "com" only begins a word (7.6), "boys'-man"; and the dollar sign
 *   ⠲ after a number's hyphen or bracket, a 4: "-$5", "fee($5)". After a mark that
 *   has a cell of its own liblouis reads ⠤ right, and a short word before the two as a
 *   word, ""it"-girl", which was ""x"-girl" with two such cells.
 */
static widechar
mark_inside_word(const widechar *cells, int start, int i, int end, int n, const word_part *part, int contracted,
		word_numbers *numbers) {
	widechar mark = cells[i];
	widechar before = i > start ? cells[i - 1] : CELL_BLANK;
	widechar next = i + 1 < end ? cells[i + 1] : CELL_BLANK;
	int letters = part->letters > 0;
	int is_after = i == numbers->marks_end;
	/* A dollar or pound sign or an apostrophe may stand between the mark and the number. */
	int has_sign = next == CELL_256 || next == letter_cell('l') || next == CELL_3;
	int is_before = is_number_at(cells, has_sign ? i + 2 : i + 1, end);
	int is_last = only_trailing_marks(cells, i + 1, end);
	/* Whether each cell is a letter or a mark here. liblouis contracts "ff"
	   after a letter sign all the same: "U+FFFD" ⠰⠠⠥⠈⠬⠠⠠⠋⠖⠙. */
	int is_spelled = is_letter_cell(before) &&
			(!contracted || (part->letter_sign && (mark != CELL_235 || next == CELL_56)));
	if (is_last && is_misread_at_end(cells, start, i, end, n, contracted))
		return (mark == CELL_2356 ? CELL_WITH : mark) | OWN_DOTS;
	if (mark == CELL_2356) {
		int open = numbers->bracket;
		/* liblouis writes ⠈ before a mark that it takes for a word, "(½)," ⠶⠈⠂. */
		int is_at_end = is_last || next == CELL_36 || (next == CELL_4 && i + 2 < end && is_trailing_mark(cells[i + 2]));
		/* "en" ⠢ and "in" ⠔ are letters too, "cem(en)t" ⠉⠑⠍⠶⠢⠶⠞. liblouis reads
		   the pair round a whole word right, "(word)". */
		int follows_letters = letters || (contracted && (before == CELL_26 || before == CELL_35));
		int is_among_letters = follows_letters && (!contracted || (!(open == 1 && is_at_end) &&
				is_bracket_among_letters(cells, start, i, end, n, open)));
		int closes, is_beside;
		if (is_square_bracket(cells, i, end, before, numbers)) return 0;
		/* "(a + b)²" */
		if (next == RAISES || next == LOWERS) {
			numbers->bracket = 0;
			return CELL_WITH | OWN_DOTS;
		}
		/* Nor does it touch a second one, "(a + b)(2)". */
		if (follows_letters && !open && next == mark && is_number_at(cells, i + 2, end)) return CELL_WITH | OWN_DOTS;
		/* "gg" never touches a hyphen (8.2a), so this one closes: "(word)-word". */
		if (contracted && follows_letters && is_before_hyphen(cells, i, end)) {
			/* But for "x(-1)", where none is open. */
			int opens = !open && is_number_at(cells, i + 2, end) && !closes_earlier_bracket(cells, i, end);
			numbers->bracket = opens ? 2 : 0;
			return (opens ? CELL_OF : CELL_WITH) | OWN_DOTS;
		}
		/* One after a hyphen closes a bracket too, one open in the word, "(pre-)war",
		   or in an earlier one; it opens one where none is, "cat-(dog)". */
		if (before == CELL_36 && (i - 1 == start || cells[i - 2] != CELL_36) && !is_at_end) {
			closes = open || (!is_bracket_among_letters(cells, start, i, end, n, 0) &&
					is_pair_open(cells, start - 1, -1, n, CELL_2356) && !is_pair_open(cells, end, 1, n, CELL_2356));
			numbers->bracket = closes ? 0 : 2;
			return (closes ? CELL_WITH : CELL_OF) | OWN_DOTS;
		}
		/* Before the word's first letter or number a second one opens too. */
		if (open && !follows_letters && numbers->marks_end < 0) return 0;
		if (!open && (is_after || is_among_letters)) open = closes_earlier_bracket(cells, i, end);
		closes = open && is_at_end;
		is_beside = is_before || is_after || is_among_letters || (open && next == mark) || (closes && open == 2);
		/* Any other among letters is "gg". */
		if (follows_letters && !is_beside && !closes) return 0;
		/* liblouis reads the word's first bracket right, but for ⠶⠄, its "]". */
		is_beside = is_beside && (i > start || next == CELL_3) && !is_last;
		numbers->bracket = open ? 0 : is_beside ? 2 : 1;
		return is_beside ? (open ? CELL_WITH : CELL_OF) | OWN_DOTS : 0;
	}
	if (mark == CELL_36) {
		/* "-.NET" ⠤⠲⠠⠠⠝⠑⠞ */
		int is_before_stop = opens_word(cells, start, i) && next == CELL_256 && i + 2 < end && cells[i + 2] == CELL_6;
		/* "com" never comes before "gg", so ⠤⠶ begins "-(e)s". */
		int is_before_bracket = next == CELL_2356 && i + 2 < end;
		/* Letters with a full stop are initials, "J.-P.", and in a word with a number they are
		   a reference's, "30.a.-f.": both hyphens need a cell of their own. */
		int is_read_right = is_after && before != CELL_256 && numbers->number_end < 0;
		int follows_mark = contracted && is_trailing_mark(before) && !is_read_right &&
				!opens_word(cells, start, i) && is_before_hyphen(cells, i, end);
		if (contracted && is_hyphen_before_capital(cells, start, i, end)) return mark | OWN_DOTS;
		return before != mark && (follows_mark || is_before_stop || ((is_before || is_before_bracket) && !is_after && !letters)) ? mark | OWN_DOTS : 0;
	}
	if (mark == CELL_256 && is_before && (before == CELL_36 || (before == CELL_2356 && numbers->bracket == 2)))
		return CELL(D1 | D2 | D4 | D6) | OWN_DOTS;
	if (is_semicolon_after_bracket(cells, start, i)) return mark | OWN_DOTS;
	if (mark == CELL_256 && next == CELL_6 && before != CELL_4 && before != CELL_456 && (opens_word(cells, start, i) || (i > start + 1 && joint_length(cells, i - 2, i) == 2))) return mark | OWN_DOTS;
	if (!is_trailing_mark(mark) || mark == CELL_3 || is_last) return 0;
	/* The dollar sign after letters is ⠈⠲ ("US$5", 13.1e), and after another
	   mark it is ⠲ ("fee[$5]"). */
	if (letters && before != CELL_4 && !is_trailing_mark(before))
		is_after = is_spelled || is_before_hyphen(cells, i, end) || is_mark_between_words(cells, start, i, end) ||
				(mark == CELL_256 && (is_before || is_full_stop(part, cells, start, i, end, numbers->marks_end)));
	return is_after ? mark | OWN_DOTS : 0;
}

/*
 * Whether `cells[i]` is a letter sign with double capitals after it, ⠰⠠⠠, and
 * then only letters up to a number, a full stop, an apostrophe, or the word's end,
 * as in "46-TH" (⠼⠙⠋⠤⠰⠠⠠⠞⠓; the manual, 12.3b), "LL.D.", and "CD's".
 */
static int
spells_capitals(const widechar *cells, int i, int end) {
	if (i + 2 >= end || cells[i] != CELL_56 || cells[i + 1] != CELL_6 || cells[i + 2] != CELL_6) return 0;
	i += 3;
	while (i < end && is_letter_cell(cells[i])) i++;
	return only_trailing_marks(cells, i, end) || is_number_at(cells, i, end) || cells[i] == CELL_256 ||
			cells[i] == CELL_3;
}

/* Whether the ending of an ordinal in capitals is at `cells[i]`, after a
   number: "21ST" ⠼⠃⠁⠠⠠⠌ and "5TH" ⠼⠑⠠⠠⠹, whose endings are one cell in both
   grades (Rule VII.29). */
static int
is_capital_ordinal_ending(const widechar *cells, int i, int end) {
	return i + 2 < end && cells[i] == CELL_6 && cells[i + 1] == CELL_6 &&
			(cells[i + 2] == CELL_34 || cells[i + 2] == CELL_1456);
}

/*
 * Whether a quotation mark at `cells[i]`, ⠦ or ⠠⠦, comes after a hyphen inside the word
 * `cells[start..end)` and opens a word there: ""stop"-"go"" (EBAE I.2). liblouis reads
 * the ⠦ as an 8, but right after a dash.
 */
static int
is_quote_after_hyphen(const widechar *cells, int start, int i, int end) {
	int mark = i < end && cells[i] == CELL_6 ? i + 1 : i;
	return i > start + 1 && cells[i - 1] == CELL_36 && cells[i - 2] != CELL_36 && mark < end && cells[mark] == CELL_236 &&
			!only_trailing_marks(cells, mark + 1, end);
}

/* Whether `cells[start..end)` has ⠨, or the cell of TextMouth's own that begins italics. */
static int
has_emphasis_sign(const widechar *cells, int start, int end) {
	for (int k = start; k < end; k++)
		if (cells[k] == CELL_46 || cells[k] == ITALIC_BEGINS) return 1;
	return 0;
}

/* A closing single quote before a hyphen or dash, "'smiley'-face" and "to-day.'--It",
   or an opening one before a dash, "'--I". The word sign "his" cannot touch
   punctuation (EBAE XIII §39, British 8.4.14). */
static int
is_single_quote_before_hyphen(const widechar *cells, int start, int i, int end) {
	if (i + 3 >= end || cells[i + 2] != CELL_36) return 0;
	return (cells[i] == CELL_356 && cells[i + 1] == CELL_3) ||
			(cells[i] == CELL_6 && cells[i + 1] == CELL_236 && cells[i + 3] == CELL_36 && opens_word(cells, start, i));
}

/*
 * Writes the word `cells[start..end)` to `out`, each number in it, and the
 * symbols and marks beside it, as liblouis reads them right (`put_number`).
 * Two numbers with nothing between them are a chapter and a verse, "6:9"
 * ⠼⠋⠼⠊ (the manual, 17.5b). In contracted EBAE a gap goes between letters and
 * the number after them, where liblouis would read "ble", and takes the place
 * of the letter sign before capitals (`spells_capitals`), after which
 * liblouis reads only the first as a capital: "7Up" for "7UP". The letters
 * after a cell of TextMouth's own and an apostrophe, "M.P.'s", get a letter
 * sign, without which ⠎ is "so" there. The "ST" and "TH" of an ordinal are
 * spelled out, where liblouis would read "/" and, uncontracted, "?".
 * A quotation that begins after a hyphen becomes a word of its own, after a gap and a
 * blank that `place_own_cells` takes out again, for liblouis reads "go" ⠛ as a letter after
 * any cell but a blank. Where the word has a sign of emphasis, which would end at the
 * blank, the mark alone is a cell of TextMouth's own.
 */
static void
sign_numbers(const widechar *cells, int start, int end, int n, int contracted, cell_list *out) {
	word_part part = {0, 0, 0, 0};
	word_numbers numbers = {-1, -1, 0, 0};
	int i = start;
	while (i < end) {
		widechar symbol = 0;
		int length = 1;
		int is_own;
		/* A filename may occupy only part of the word. Its punctuation
		   outside the indicators is literary, as in "(.exe)-test". */
		if (cells[i] == CELL_456 && i + 1 < end && cells[i + 1] == CELL_346) {
			int after;
			if (!end_of_computer_braille(cells, i, end, &after)) after = end;
			put_cells(out, cells, i, after);
			i = after;
			/* After a computer capital, liblouis takes a letter sign
			   for a semicolon or part of a contraction. Give the letter
			   its own word. place_own_cells takes the gap back out. */
			if (i < end && cells[i] == CELL_56) {
				put_cell(out, OWN_DOTS);
				put_cell(out, CELL_BLANK);
			}
			memset(&part, 0, sizeof part);
			numbers.marks_end = i;
			/* liblouis can take the bracket of "=f'(x)" or "=f''(x)"
			   for a digit. Three apostrophes are an ellipsis (I §7). */
			int bracket = i;
			while (bracket < end && bracket - i < 2 && cells[bracket] == CELL_3) bracket++;
			if (bracket < end && cells[bracket] == CELL_2356) numbers.marks_end = bracket;
			continue;
		}
		if (cells[i] == RAISES || cells[i] == LOWERS) {
			/* The number after it is no "ble". */
			memset(&part, 0, sizeof part);
			put_cell(out, cells[i++]);
			continue;
		}
		if (is_number_at(cells, i, end) &&
				(!contracted || part.letters == 0 || is_number_after_letters(&part, cells, i, end))) {
			if (i == numbers.number_end && is_digit_cell(cells[i - 1])) put_cell(out, CELL_25 | OWN_DOTS);
			if (contracted && part.letters > 0) put_cell(out, OWN_DOTS);
			i = put_number(cells, i, end, contracted, out);
			numbers.number_end = numbers.marks_end = i;
			memset(&part, 0, sizeof part);
			continue;
		}
		if (i == numbers.number_end && is_capital_ordinal_ending(cells, i, end)) {
			put_cells(out, cells, i, i + 2);
			put_letters(out, cells[i + 2] == CELL_34 ? "st" : "th");
			i += 3;
			continue;
		}
		/* ⠇ is £ only where nothing says that it is a letter. */
		if (cells[i] == CELL_4 || (part.letters == 0 && !part.letter_sign && !(i > start && cells[i - 1] == CELL_6)))
			symbol = symbol_beside_number(cells, i, end, n, i == numbers.number_end, &length);
		if (symbol == 0 && is_lone_symbol(&part, cells, start, i, end)) {
			symbol = cells[i + 1] | OWN_DOTS;
			length = 2;
		}
		if (is_quote_after_hyphen(cells, start, i, end)) {
			memset(&part, 0, sizeof part);
			if (has_emphasis_sign(cells, start, i)) {
				length = cells[i] == CELL_6 ? 2 : 1;
				symbol = (length == 2 ? CELL_6 : CELL_356) | OWN_DOTS;
			} else {
				put_cell(out, OWN_DOTS);
				put_cell(out, CELL_BLANK);
				start = i;
			}
		} else if (is_single_quote_before_hyphen(cells, start, i, end)) {
			symbol = CELL_6 | OWN_DOTS;
			length = 2;
			numbers.marks_end = i + length;
			memset(&part, 0, sizeof part);
		}
		if (symbol == 0) {
			symbol = mark_inside_word(cells, start, i, end, n, &part, contracted, &numbers);
			if (symbol != 0) {
				if (cells[i] != CELL_36) numbers.marks_end = i + 1;
				memset(&part, 0, sizeof part);
			}
		}
		is_own = symbol != 0;
		if (!is_own) {
			add_to_part(&part, cells, start, i, contracted);
			symbol = contracted && spells_capitals(cells, i, end) ? OWN_DOTS : cells[i];
		}
		put_cell(out, symbol);
		i += length;
		if (contracted && is_own && i + 1 < end && cells[i] == CELL_3 && is_letter_cell(cells[i + 1])) {
			put_cell(out, cells[i++]);
			put_cell(out, CELL_56);
		}
	}
}

/*
 * In computer braille, between ⠸⠬ and ⠸⠱, each cell is the character that braille ASCII
 * has for it, and ⠸ before it makes it a capital, or the second sign of six cells: "{"
 * ⠸⠪, "_" ⠸⠸ (BANA, Computer Braille Code, 2000, 4.2 and its list of symbols). American
 * books write addresses and file names so, and liblouis reads them as words:
 * "info@aph.org" was "infoàphorg", and "www.loc.gov/nls" "wwwloc.govstnls" (December
 * 22, 2026).
 *
 * So `write_computer_braille` gives each of these cells dot 8, which makes it a cell of
 * TextMouth's own whose print is its sign in braille ASCII (`own_cell_at`). A capital has
 * dot 7, as in eight-dot braille, and liblouis's tables read it. A mark's second sign has
 * both dots (`OWN_CELLS`).
 */

/*
 * BANA, Computer Braille Code (2000), §§3.6, 11.2. In text, caps lock ⠸⠜,
 * emphasis ⠸⠡ and a shape ⠸⠫ can begin computer braille without ⠸⠬. The
 * matching ⠸⠱ is still required. A shape takes an end sign of its own
 * (§16.1), and emphasis ends with ⠸⠌ (§10.1). An inner blank can mean a
 * list of signs, or "whose" (also ⠸⠱). A second ⠸⠬ starts a fresh search.
 *
 * Given the opening pair at i, sets *after just beyond the end and returns
 * 1. On failure returns 0 with *after at the next place to look, so that
 * repeated capitals with no end take only one scan. ⠸ and the cell after
 * it are one sign, even in ⠸⠸⠱ ("_:").
 */
static int
end_of_computer_braille(const widechar *cells, int i, int n, int *after) {
	int implicit = cells[i + 1] != CELL_346;
	int shapes = 0, emphasis = 0, other_code = 0;
	*after = i + 2;
	if (*after >= n || cells[*after] == CELL_BLANK) return 0;
	if (!implicit) i += 2;
	for (; i + 1 < n; i++) {
		if (cells[i] != CELL_456) continue;
		widechar sign = cells[++i];
		if (sign == CELL_346) {
			*after = i - 1;
			return 0;
		}
		/* Nemeth and half-line shifts also take ⠸⠱. Don't infer the
		   beginning of a passage from their end (§§12, 15). */
		if (is_one_of(sign, "%#?")) other_code = 1;
		if (sign == CELL_1246) shapes++;
		if (is_one_of(sign, "*")) emphasis = 1;
		if (sign == CELL_34) emphasis = 0;
		if (sign != CELL_156) continue;
		if (shapes > 0) {
			shapes--;
			continue;
		}
		*after = i + 1;
		return cells[i - 2] != CELL_BLANK && (!implicit || (!emphasis && !other_code));
	}
	*after = n;
	return 0;
}

/*
 * Gives every complete passage its ⠸⠬ and ⠸⠱, which protect it from the
 * literary passes. Neither sign produces print. Returns a copy of at most
 * n cells (each alternative opening replaces ⠸⠬), or NULL if none needed
 * or out of memory. ⠸⠜ makes all letters capitals up to ⠸⠣ or a blank
 * (§§4.3–4.4). Leave out the signs of emphasis, ⠸ before an isolated mark
 * (§8.1), and ⠸⠯ and the blank at a line break (§6.1).
 */
static widechar *
write_computer_braille(const widechar *cells, int n, int *count) {
	cell_list out = {NULL, 0, NULL, 0};
	int copied = 0;
	for (int next = 0; next + 1 < n;) {
		int start = next++;
		if (cells[start] != CELL_456 || !is_one_of(cells[next], "+>*$")) continue;
		if (!end_of_computer_braille(cells, start, n, &next)) continue;
		if (out.cells == NULL) {
			out.cells = malloc((size_t)n * sizeof *cells);
			if (out.cells == NULL) return NULL;
		}
		put_cells(&out, cells, copied, start);
		put_letters(&out, "_+");
		int capitals = 0;
		int end = next - 2;
		for (int i = cells[start + 1] == CELL_346 ? start + 2 : start; i < end; i++) {
			widechar cell = cells[i];
			if (cell == CELL_BLANK) {
				put_cell(&out, cell);
				capitals = 0;
			} else if (cell != CELL_456) {
				put_cell(&out, cell | (capitals && is_letter_cell(cell) ? D7 : D8));
			} else {
				cell = cells[++i];
				if (cell == CELL_345 || cell == CELL_126)
					capitals = cell == CELL_345;
				else if (cell == CELL_AND)
					i += cells[i + 1] == CELL_BLANK;
				else if (cell == CELL_1246)
					/* A shape holds its description. On a key only the legend
					   after the k is print (§§13.1–13.2). */
					i += i + 3 < end && cells[i + 1] == letter_cell('k') &&
							!(cells[i + 2] == CELL_456 && cells[i + 3] == CELL_156);
				else if (is_letter_cell(cell))
					put_cell(&out, cell | D7);
				else if (!is_one_of(cell, "*/:"))
					put_cell(&out, cell | (is_one_of(cell, "@[\\]^") ? OWN_DOTS : D8));
			}
		}
		put_letters(&out, "_:");
		copied = next;
	}
	if (out.cells != NULL) {
		put_cells(&out, cells, copied, n);
		*count = out.count;
	}
	return out.cells;
}

/*
 * The length of liblouis's notation for one of TextMouth's own cells at
 * `t->chars[k]`, "\278/" for ⣂, with the cell's print in `*print`; 0 for
 * none. liblouis writes all of it from one cell, which tells it from a
 * backslash, digits, and a slash that the braille itself spells.
 */
static int
own_cell_at(const translation *t, int k, widechar *print) {
	unsigned dots = 0;
	int i = k + 1;
	if (t->chars[k] != '\\') return 0;
	for (; i < t->length && t->chars[i] >= '1' && t->chars[i] <= '8'; i++) dots |= 1u << (t->chars[i] - '1');
	if (i >= t->length || t->chars[i] != '/' || t->input_pos[i] != t->input_pos[k]) return 0;
	if ((dots & OWN_DOTS) == D8) {
		*print = (widechar)CELL_SIGNS[dots & 0x3Fu];
		return i + 1 - k;
	}
	for (size_t own = 0; own < sizeof OWN_CELLS / sizeof OWN_CELLS[0]; own++) {
		if (dots != (OWN_CELLS[own].dots | OWN_DOTS)) continue;
		*print = OWN_CELLS[own].print;
		return i + 1 - k;
	}
	return 0;
}

/* What the superscripts and the subscripts of Unicode's block of them are; ¹ ² ³ are elsewhere. */
static const char LEVELS[] = "0i  456789+-=()n0123456789+-=() aeox hklmnpst";

/* `print`, a digit, a sign, or a letter, as a superscript (`is_raised`) or a subscript; a character that print has no such
   one of, itself. */
static widechar
at_level(widechar print, int is_raised) {
	if (is_raised && print == '1') return 0xB9;
	if (is_raised && (print == '2' || print == '3')) return 0xB0 + (print - '0');
	if (print == 0x2212) print = '-';
	for (widechar c = is_raised ? FIRST_RAISED : FIRST_LOWERED; c < (is_raised ? FIRST_LOWERED : LAST_LOWERED + 1); c++)
		if (print > ' ' && (widechar)LEVELS[c - FIRST_RAISED] == print) return c;
	return print;
}

/* The plain character that `print` is, raised or lowered (`*is_raised`); 0 for one that is neither. */
static char
level_base(widechar print, int *is_raised) {
	*is_raised = print < FIRST_LOWERED;
	if (print == 0xB9) return '1';
	if (print == 0xB2 || print == 0xB3) return (char)('0' + (print - 0xB0));
	if (print < FIRST_RAISED || print > LAST_LOWERED || LEVELS[print - FIRST_RAISED] == ' ') return 0;
	return LEVELS[print - FIRST_RAISED];
}

/*
 * Puts the print of TextMouth's own cells into `t`, in place of liblouis's
 * notation for them, each with its cell's emphasis, and nothing in place of a
 * gap and of a blank right after one (`sign_numbers`). The figures after RAISES or LOWERS become raised or lowered.
 * The characters after a cell move, so `t->output_pos` no longer fits; nothing reads it after this.
 */
static void
place_own_cells(translation *t) {
	int count = 0;
	widechar level = 0;
	for (int k = 0; k < t->length;) {
		widechar print = t->chars[k];
		int length = own_cell_at(t, k, &print);
		if (length > 0 && print == PARTS_WORDS) {
			if (count > 0 && t->chars[count - 1] == ' ') count--;
			k += length + (k + length < t->length && t->chars[k + length] == ' ');
			continue;
		}
		if (length > 0 && (print == FIRST_RAISED || print == FIRST_LOWERED)) {
			level = print;
			print = 0;
		} else if (level != 0 && (length == 0 || print != 0)) {
			widechar moved = at_level(print, level == FIRST_RAISED);
			if (moved == print) level = 0;
			print = moved;
		}
		if (length == 0 || print != 0) {
			t->chars[count] = print;
			t->typeform[count] = t->typeform[k];
			t->input_pos[count++] = t->input_pos[k];
		}
		k += length > 0 ? length : 1;
		/* The gap's notation is "\78/"; the signs of italics have more dots, and no blank of ours after them. */
		if (length == 4 && print == 0 && k < t->length && t->chars[k] == ' ') k++;
	}
	t->length = count;
}

/*
 * Whether `table` reads numbers as `sign_numbers` writes them: all ten digits
 * after ⠼, a mark of TextMouth's own, and more digits after another ⠼. The
 * bundled Tamil table, which also writes emphasis in EBAE's signs, reads ⠼
 * as a letter, and grade 3 reads ⠚ in a number as "just", so both keep
 * liblouis's own reading.
 */
static int
reads_signed_numbers(const char *table) {
	static const char number[] = "abcdefghij,ab";
	static const char expected[] = "1234567890,12";
	widechar cells[16];
	translation print;
	int count = 0;
	int same;
	cells[count++] = CELL_3456;
	for (const char *c = number; *c != '\0'; c++) {
		cells[count++] = *c == ',' ? CELL_2 | OWN_DOTS : letter_cell(*c);
		if (*c == ',') cells[count++] = CELL_3456;
	}
	if (!translate(table, 0, cells, NULL, count, 1, &print)) return 0;
	place_own_cells(&print);
	same = (size_t)print.length == strlen(expected);
	for (int k = 0; same && k < print.length; k++) same = print.chars[k] == (widechar)expected[k];
	free_translation(&print);
	return same;
}

/* MARK: - Fixing EBAE's known misreadings */

/*
 * What contracted EBAE's table (liblouis's en-us-g2.ctb) misreads in a book
 * set in it, as the Life of Pi braille showed on November 13, 2026 (a 2003
 * transcription in the old code, 4 volumes, read with the default UEB table
 * and then with EBAE): each is fixed here, in TextMouth's own pass over the
 * cells before liblouis reads them, so that it holds for any table that
 * reads EBAE, the bundled or this Mac's, which TextMouth never edits. The
 * pass only rewrites the cells into cells that liblouis reads right: spaced
 * apart, or spelled out in letters (which liblouis reads exactly as it reads
 * the contraction's letters in print), so the emphasis pass and its safety
 * net (`read_ebae`) read the very same cells.
 * - Wordsigns written together, ⠷⠮ "of the", ⠯⠮ "and the", ⠷⠁ "of a", ⠾⠁
 *   "with a", ⠿⠮ "for the", ⠾⠮ "with the": EBAE joins them into one unit,
 *   and the table has no rule for it, so they came back "ofthe". A run of
 *   two or more of these cells, with nothing else, is spaced into words.
 * - "ing" before a hyphen or dash, ⠬⠤: the table reads the two cells as
 *   "±", so "moving-in" came back "mov±in". The "ing" is spelled out.
 * - ⠠⠌⠲, "Still." or "St.": the table reads "St." always. It is read "St."
 *   only with a capital sign and a capitalized word after it ("St. Paul");
 *   any other ⠌⠲ is "still." (the capital sign aside), spelled out.
 * - "be" ⠆ after an opening parenthesis ⠶: the table reads the two cells as
 *   "}", so "(because it" came back "}can it". It is spelled out, with the
 *   rest of a shortform that begins with it.
 * - A letter with a full stop: the table reads the word that the letter stands for,
 *   "to M. Waldman" as "to More. Waldman". Where the words around it say that it
 *   is a letter (`is_initial`), it gets a letter sign; and so does a Roman
 *   numeral, "Chapter V" (`is_numeral`), which the table reads as "Chapter Very".
 * - A contraction before an apostrophe, "friend's" ⠋⠗⠄⠎: the table reads its
 *   letters, "fr's". It is spelled out (`spell_before_apostrophe`). In capitals
 *   liblouis writes the ending so that it reads it as a word: "KING'S" as
 *   "KING'So" (`put_capital_ending`).
 * - ⠆⠋ and ⠆⠎ inside a word, "before" and "beside", or "be" and a letter: the
 *   table reads the shortforms, "befuddled" as "beforeuddled" and "besieged"
 *   as "besideieged". They are spelled out there (`spell_be`).
 */

/*
 * Reads the word signs in `cells[i..end)`, each with the capital sign it may
 * have, into `*after`, the cell after the last of them, and returns how
 * many there are. `*not_a` counts those that are not "a".
 */
static int
scan_word_signs(const widechar *cells, int i, int end, int *after, int *not_a) {
	int count = 0;
	*not_a = 0;
	for (;;) {
		int at = i;
		if (at < end && cells[at] == CELL_6) at++;
		if (at >= end || !is_word_sign_cell(cells[at])) break;
		if (cells[at] != CELL_A) (*not_a)++;
		count++;
		i = at + 1;
	}
	*after = i;
	return count;
}

/*
 * The end of two or more joined word signs at `cells[lead..end)`, at least
 * one of them not "a", or 0 for a single word. Only closing marks or a
 * slash may follow ("a and/or" ⠁⠯⠸⠌⠕⠗).
 */
static int
word_signs_end(const widechar *cells, int lead, int end) {
	int after;
	int not_a;
	int count = scan_word_signs(cells, lead, end, &after, &not_a);
	/* The app's gap stands before a slash in British braille. */
	if (count < 2 || not_a == 0 || !(only_trailing_marks(cells, after, end) || joint_length(cells, after, end) == 2 || cells[after] == CELL(OWN_DOTS)))
		return 0;
	/* A capitalized "the" and "a" is the name "Thea" (⠠⠮⠁), not "The a". */
	if (count == 2 && after == lead + 3 && cells[lead] == CELL_6 && cells[lead + 1] == CELL_THE &&
			cells[lead + 2] == CELL_A)
		return 0;
	return after;
}

/* Part the joined words at `cells[lead..end)` by blanks, preserving their marks.
   Return 0 if there are none (EBAE XI §37). */
static int
split_word_signs(const widechar *cells, int start, int lead, int end, cell_list *out) {
	int after = word_signs_end(cells, lead, end);
	if (!after) return 0;
	put_cells(out, cells, start, lead);
	for (int i = lead; i < after;) {
		int sign = cells[i] == CELL_6 ? i + 2 : i + 1;
		put_cells(out, cells, i, sign);
		if (sign < after) put_cell(out, CELL_BLANK);
		i = sign;
	}
	put_cells(out, cells, after, end);
	return 1;
}

/* Whether a sentence ends with the word `cells[first..end)`, or there is no word:
   its last cell, before closing quotation marks and parentheses, is a period ⠲, an
   exclamation mark ⠖, or a question mark ⠦, or TextMouth's own cell of one. One cell
   alone is a word, "was" ⠴ or "his" ⠦. */
static int
ends_sentence(const widechar *cells, int first, int end) {
	widechar mark = CELL_BLANK;
	if (end - first == 1) return 0;
	for (; end > first; end--) {
		mark = (widechar)(cells[end - 1] & ~OWN_DOTS);
		if (mark != CELL_356 && mark != CELL_2356) break;
	}
	return end == first || mark == CELL_256 || mark == CELL_235 || mark == CELL_236;
}

/* Whether the word before the one at `cells[start]` is capitalized and ends no
   sentence. 0 when no word is before it. */
static int
follows_unfinished_capitalized_word(const widechar *cells, int start) {
	int end;
	int first = word_before(cells, start, &end);
	return !ends_sentence(cells, first, end) && cells[first] == CELL_6;
}

/*
 * Writes `cells[lead..end)` as "still" and its period, when it is ⠌⠲ and the
 * marks that may end a word, with a capital sign or without, unless it can
 * be "St.": a capital sign, and either the next word capitalized ("St.
 * Paul"), or the word before it a capitalized one that does not end a
 * sentence ("Main St." at a paragraph's end, or before "and"). "Still." ends a
 * sentence, whatever follows it, but the cells are the same, and a
 * capitalized word after the period is most often a name; it is read when
 * ⠠⠌⠲ is the whole record, or follows a sentence's end. Returns 1 when it
 * wrote the word, 0 when it did not.
 */
static int
spell_still(const widechar *cells, int start, int lead, int end, int n, cell_list *out) {
	int i = lead;
	int capital = i < end && cells[i] == CELL_6;
	if (capital) i++;
	if (i + 1 >= end || cells[i] != CELL_34 || cells[i + 1] != CELL_256 ||
			!only_trailing_marks(cells, i + 1, end))
		return 0;
	if (capital && (next_word_is_capitalized(cells, end, n) || follows_unfinished_capitalized_word(cells, start)))
		return 0;
	put_cells(out, cells, start, i);
	put_letters(out, "still");
	put_cells(out, cells, i + 1, end);
	return 1;
}

/* Whether the word at `cells[i]`, before `cells[end]`, is one letter and a full stop,
   "J." ⠠⠚⠲, with a capital sign when `capital` is set, and maybe closing marks. */
static int
is_letter_with_stop(const widechar *cells, int i, int end, int capital) {
	if (capital && !(i < end && cells[i++] == CELL_6)) return 0;
	if (i + 1 >= end || !is_letter_cell(cells[i]) || cells[i + 1] != CELL_256) return 0;
	for (i += 2; i < end && cells[i] != CELL_BLANK; i++)
		if (!is_closing_mark(cells[i])) return 0;
	return 1;
}

/* Whether the word `cells[first..end)` is "Mr.", "Mrs.", or "Dr.", which ends no sentence. */
static int
is_title(const widechar *cells, int first, int end) {
	return end - first > 3 && cells[first] == CELL_6 && cells[end - 1] == CELL_256 &&
			(spells(cells, first + 1, end - 1, "mr") || spells(cells, first + 1, end - 1, "mrs") ||
					spells(cells, first + 1, end - 1, "dr"));
}

/*
 * Whether the letter with a full stop that begins at `cells[start]` stands beside
 * another one, with letters of more than one kind among them: "J. R. R. Tolkien" are
 * initials, and "Go. Go. Go." is no name. `*next` is set to the word after them. Four
 * words on either side are enough for a name.
 */
static int
is_among_initials(const widechar *cells, int start, int n, int *next) {
	int first = start;
	widechar letter = CELL_BLANK;
	int differ = 0;
	for (int k = 0; k < 4; k++) {
		int last_end;
		int last = word_before(cells, first, &last_end);
		if (!is_letter_with_stop(cells, last, last_end, 1)) break;
		first = last;
	}
	for (int k = 0; k < 9 && is_letter_with_stop(cells, first, n, 1); k++) {
		differ |= letter != CELL_BLANK && letter != cells[first + 1];
		letter = cells[first + 1];
		while (first < n && cells[first] != CELL_BLANK) first++;
		first = word_after(cells, first, n);
	}
	*next = first;
	return differ;
}

/*
 * Whether the word `cells[start..end)` of `cells[0..n)`, which begins at
 * `cells[lead]` after its opening marks and a joined "to", "into", or "by" from
 * `cells[joined]` on, is a letter with a full stop and not the word that the letter
 * stands for: an initial, "M. Waldman", or an outline's letter, "b.". Neither has a
 * letter sign (Rule II.12.b), so "M." and "More." are the same cells, and only what
 * is around them tells. It is a letter
 * - before a mark that ends no sentence: "Smith, J., and";
 * - in lowercase, where a paragraph begins with it, after a bracket, "(c. 1850)",
 *   beside another one, "i. e.", and before a number as "p.", "v.", "c.", or "b.";
 * - with a capital, after "Mr.", among other initials, before a word without a
 *   capital, "J. was", and inside a sentence: "vitamin C. The";
 * - with a capital where a sentence begins, before a name: a capitalized word of
 *   more than two cells, as "The", "He", "There", and most words that begin a
 *   sentence are not. The word stays there for the letters whose words are
 *   sentences of their own now and then: "Go. Leave me.", "Quite. Shall we?"
 * "More" and "Will" are names themselves, so "M." has to come before a name, and "W."
 * between two capitalized words, "George W. Bush". The word after a closing mark
 * tells nothing: ""So." he said".
 */
static int
is_initial(const widechar *cells, int start, int joined, int lead, int end, int n) {
	int capital = lead < end && cells[lead] == CELL_6;
	int letter = lead + capital;
	int next = word_after(cells, end, n);
	int last = joined;
	int last_end = lead;
	int stop, after_capital, is_name;
	widechar opening = joined > start ? cells[joined - 1] : CELL_BLANK;
	widechar mark = letter + 2 < end ? (widechar)(cells[letter + 2] & ~OWN_DOTS) : CELL_BLANK;
	if (!is_letter_with_stop(cells, lead, end, capital)) return 0;
	if (mark == CELL_2 || mark == CELL_23 || mark == CELL_25) return 1;
	/* The joined word is the one before the letter. */
	if (joined == lead) last = word_before(cells, start, &last_end);
	if (!capital) {
		if (mark != CELL_BLANK || opening == CELL_236) return 0;
		if (last == last_end || opening == CELL_2356) return next < n;
		if (is_letter_with_stop(cells, next, n, 0)) return 1;
		if (last_end - last == 2 && is_letter_with_stop(cells, last, last_end, 0)) return 1;
		return is_number_at(cells, next, n) && is_one_of(cells[letter], "pvcb");
	}
	if (is_title(cells, last, last_end) || is_among_initials(cells, lead, n, &next)) return 1;
	stop = next;
	/* The next word begins with no capital. A number and a dash tell nothing. */
	if (mark == CELL_BLANK && next < n && cells[next] != CELL_6 && cells[next] != CELL_3456 && cells[next] != CELL_36)
		return 1;
	while (stop < n && cells[stop] != CELL_BLANK) stop++;
	while (stop > next && is_closing_mark(cells[stop - 1])) stop--;
	is_name = mark == CELL_BLANK && stop - next > 3 && cells[next] == CELL_6;
	after_capital = last < last_end && cells[last] == CELL_6;
	if (joined == lead && (opening == CELL_236 || ends_sentence(cells, last, last_end)))
		return is_name && is_one_of(cells[letter], "bcefhjklm");
	if (cells[letter] == letter_cell('w')) return is_name && after_capital;
	if (cells[letter] == letter_cell('m')) return is_name;
	return is_name || !after_capital || cells[last_end - 1] == CELL_2;
}

/* Whether `cells[from..end)` is exactly the letters and signs of `letters` (`letter_cell`). */
static int
spells(const widechar *cells, int from, int end, const char *letters) {
	if ((size_t)(end - from) != strlen(letters)) return 0;
	for (int k = from; k < end; k++)
		if (cells[k] != letter_cell(letters[k - from])) return 0;
	return 1;
}

/* Whether `cells[from..end)` is one of the `count` words of `words` (`spells`). */
static int
spells_one_of(const widechar *cells, int from, int end, const char *const *words, size_t count) {
	for (size_t k = 0; k < count; k++)
		if (spells(cells, from, end, words[k])) return 1;
	return 0;
}

/*
 * The first letter of the ending after the apostrophe at `cells[i]`, 's or 'll: one or
 * two letters up to the word's closing marks or a hyphen, and maybe the capital signs
 * that liblouis writes before them in a word in capitals, "KING'S" ⠠⠠⠅⠬⠄⠠⠎, where
 * the manual has none (3.2a). `*stop` is set to the cell after them. 0 for none, and
 * after ⠠⠄, which is no apostrophe: it begins a transcriber's note, "Not all" ⠠⠄⠠⠝.
 */
static int
ending_after(const widechar *cells, int i, int end, int *stop) {
	int letter = i + 1;
	if (i >= end || cells[i] != CELL_3 || (i > 0 && cells[i - 1] == CELL_6)) return 0;
	while (letter < end && cells[letter] == CELL_6) letter++;
	*stop = letter;
	while (*stop < end && is_letter_cell(cells[*stop])) (*stop)++;
	return *stop > letter && *stop <= letter + 2 && (*stop == end || is_closing_mark(cells[*stop])) ? letter : 0;
}

/* Whether `cells[from..end)` is an ending that English adds to a word with an
   apostrophe: 's, 't, 'd, 'll, 've, or 're. "Ch'an" and "T'ai chi" have none. */
static int
is_english_ending(const widechar *cells, int from, int end) {
	return (end - from == 1 && is_one_of(cells[from], "std")) || spells(cells, from, end, "ll") ||
			spells(cells, from, end, "ve") || spells(cells, from, end, "re");
}

/*
 * Writes the contraction at `cells[i]` in letters where an ending follows it
 * (`is_english_ending`) and liblouis reads its letters there, "fr's" for "friend's".
 * These contractions may stand before an apostrophe (the manual, 4.2a, 5.2a, and
 * appendix, L), in liblouis's books and in British ones "this'll" and "which'll" too
 * (British Braille, 2004, 8.2.3). A letter that means a letter has a letter sign, "p's"
 * ⠰⠏⠄⠎ (12.1d), but not in liblouis's books, so ⠉⠄⠎ stays "c's" there, which is
 * rarely "can's". Returns the cell to go on with, the apostrophe, or `i` when it wrote
 * nothing.
 */
static int
spell_before_apostrophe(const widechar *cells, int i, int end, cell_list *out) {
	static const struct {
		const char *braille;
		const char *print;
	} words[] = {
			{"p", "people"}, {"s", "so"}, {"t", "that"}, {"w", "will"}, {"*", "child"}, {"/", "still"},
			{"?", "this"}, {":", "which"}, {"*n", "children"}, {"fr", "friend"}, {"td", "today"},
			{"tm", "tomorrow"}, {"tn", "tonight"}, {"ei", "either"}, {"nei", "neither"}, {"m/", "must"},
			{"m/n", "mustn"},
	};
	for (size_t k = 0; k < sizeof words / sizeof words[0]; k++) {
		int apostrophe = i + (int)strlen(words[k].braille);
		int stop;
		int ending = ending_after(cells, apostrophe, end, &stop);
		if (ending == 0 || !is_english_ending(cells, ending, stop)) continue;
		if (!spells(cells, i, apostrophe, words[k].braille)) continue;
		put_letters(out, words[k].print);
		return apostrophe;
	}
	return i;
}

/*
 * Whether ⠰ in a word reaches over the marks, a hyphen, or a dash at `cells[i]` to a
 * word of up to three letters after them, which would be its letters then, and not the
 * word that they stand for: "V--It", "DON'T--I".
 */
static int
reaches_a_wordsign(const widechar *cells, int i, int end) {
	int first;
	while (i < end && (is_closing_mark(cells[i]) || cells[i] == CELL_6)) i++;
	first = i;
	while (i < end && is_letter_cell(cells[i])) i++;
	/* The letters ch after the dash are already spelled out. The
	   word "child" there is a single ⠡ (Rule XI §36). */
	return i > first && i <= first + 3 && (i == end || is_closing_mark(cells[i])) && !spells(cells, first, i, "ch");
}

/*
 * Writes the apostrophe at `cells[i]`, in the word whose letters begin at
 * `cells[lead]`, and the capital signs after it that liblouis writes in a word in
 * capitals (`ending_after`), as it reads them right: with ⠰, "KING'S" ⠠⠠⠅⠬⠄⠠⠰⠎,
 * for without it the ending is a word, "KING'So"; and without them after a contraction
 * of one cell, whose capital signs stand for the ending too, "IT'S" ⠠⠠⠭⠄⠎ (not those
 * of "I'M"), and where ⠰ would spoil a word after it (`reaches_a_wordsign`):
 * "DON't--I". `is_spelled` says that the contraction was spelled out. Returns the cell
 * to go on with, `i` when it wrote nothing.
 */
static int
put_capital_ending(const widechar *cells, int lead, int i, int end, int is_spelled, cell_list *out) {
	int stop;
	int letter = ending_after(cells, i, end, &stop);
	int is_contraction = !is_spelled && i - 3 >= lead && cells[i - 2] == CELL_6 && cells[i - 3] == CELL_6 && !is_one_of(cells[i - 1], "aio");
	if (letter <= i + 1) return i;
	put_cell(out, CELL_3);
	if (!is_contraction && !reaches_a_wordsign(cells, stop, end)) {
		put_cells(out, cells, i + 1, letter);
		put_cell(out, CELL_56);
	}
	return letter;
}

/*
 * Whether the word `cells[start..end)` of `cells[0..n)` is a Roman numeral of one
 * letter by the word before it, "Chapter V", and not the word that the letter stands
 * for. A numeral in capitals has no letter sign (VII.30), so "V" and "Very" are the
 * same cells. After "chapter" each such letter is a numeral. After the parts of other
 * books and of plays V is one, and so is X but where "It" could stand in a title,
 * before a capitalized word, a question mark, or an exclamation mark: "The Part It
 * Played". L is none there: "Act Like a Lady". V and X are numerals by the same rules
 * after a king's or a pope's name, for a transcriber spells "Very" out where a numeral
 * could be meant (the manual, 14.1f): "George V was". X is one after the names alone that
 * have a tenth, and neither is after a name in capitals before a word without them, which
 * is who speaks in a play: "GEORGE It was cold."
 */
static int
is_numeral(const widechar *cells, int start, int end, int n) {
	static const char *const divisions[] = {"*apt]", "\"p", "book", "act", "sc5e", "sec;n", "volume"};
	/* As liblouis writes them, the names of the kings and popes that books number most often: those with a tenth, and the others. */
	static const char *const tenths[] = {"*>les", "l\\is", "fr$]ick", "pius", "leo"};
	static const char *const fifths[] = {"george", "h5ry", "$w>d", "james", "philip", "f]d9&", "paul"};
	size_t count = sizeof divisions / sizeof divisions[0];
	size_t k = 0;
	int is_ruler = 0;
	int last_end;
	int last = word_before(cells, start, &last_end);
	int has_capitals = last + 1 < last_end && cells[last] == CELL_6 && cells[last + 1] == CELL_6;
	int next = word_after(cells, end, n);
	widechar mark = start + 2 < end ? (widechar)(cells[start + 2] & ~OWN_DOTS) : CELL_BLANK;
	if (start + 1 >= end || cells[start] != CELL_6 || (start + 2 < end && !is_closing_mark(mark))) return 0;
	while (last < last_end && cells[last] == CELL_6) last++;
	if (!(has_capitals && mark == CELL_BLANK && next < n && cells[next] != CELL_6))
		is_ruler = spells_one_of(cells, last, last_end, tenths, sizeof tenths / sizeof tenths[0]) ||
				(cells[start + 1] == letter_cell('v') && spells_one_of(cells, last, last_end, fifths, sizeof fifths / sizeof fifths[0]));
	/* "Chapters V and X". */
	if (last_end - last > 1 && cells[last_end - 1] == letter_cell('s')) last_end--;
	while (k < count && !spells(cells, last, last_end, divisions[k])) k++;
	/* "V-X" are two numerals, and "V--It" is one and a word. */
	if ((k == count && !is_ruler) || (reaches_a_wordsign(cells, start + 2, end) &&
			!(start + 4 < end && mark == CELL_36 && cells[start + 3] == CELL_6)))
		return 0;
	if (k == 0) return is_one_of(cells[start + 1], "vxlc");
	return cells[start + 1] == letter_cell('v') ||
			(cells[start + 1] == letter_cell('x') && mark != CELL_235 && mark != CELL_236 &&
					(mark != CELL_BLANK || next >= n || cells[next] != CELL_6));
}

/*
 * Whether ⠆⠋ before `cells[after]` is "before" in a compound: "beforementioned", or
 * "beforetime" ⠆⠋⠐⠞. "be" and "f" go on with a vowel, "l", or "r", or a contraction
 * that begins with a vowel: "befall", "befriend", "befinger" ⠆⠋⠬⠻.
 */
static int
is_before_compound(const widechar *cells, int after, int end) {
	return is_one_of(cells[after], "bcdfghjkmnpqstvwxz;/") ||
			(cells[after] == CELL_5 && after + 1 < end && cells[after + 1] == letter_cell('t'));
}

/*
 * Writes the "be" ⠆ at `cells[i]`, in the word `cells[start..end)`, in letters
 * when a parenthesis that opens a word stands before it and more of the word
 * after it; a shortform, such as "because" ⠆⠉, in all of its letters. Returns
 * the cell to go on with, `i` when it wrote nothing.
 */
static int
spell_be_after_bracket(const widechar *cells, int start, int i, int end, cell_list *out) {
	static const struct {
		const char *letters;
		const char *word;
	} shortforms[] = {
			{"c", "because"}, {"f", "before"}, {"h", "behind"}, {"l", "below"}, {"n", "beneath"},
			{"s", "beside"}, {"ss", "besides"}, {"t", "between"}, {"y", "beyond"},
	};
	int last = i + 1;
	if (cells[i] != CELL_23 || i == start || cells[i - 1] != CELL_2356 || !opens_word(cells, start, i - 1)) return i;
	while (last < end && is_upper_sign(cells[last]) && !(cells[last] & OWN_DOTS)) last++;
	if (last == i + 1) return i;
	if (cells[i + 1] == CELL_124 && i + 2 < end && is_before_compound(cells, i + 2, end)) last = i + 2;
	for (size_t k = 0; k < sizeof shortforms / sizeof shortforms[0]; k++) {
		if (!spells(cells, i + 1, last, shortforms[k].letters)) continue;
		put_letters(out, shortforms[k].word);
		return last;
	}
	put_letters(out, "be");
	return i + 1;
}

/*
 * Whether ⠤ at `cells[i]` is the "com" of the first word after a single quotation mark
 * ⠠⠦, maybe with a joined "to" or a capital sign before it, "'Come": liblouis reads
 * ⠦⠤ there as "his" and a hyphen.
 */
static int
is_com_after_single_quote(const widechar *cells, int start, int i, int end) {
	int k = i;
	if (cells[i] != CELL_36 || i + 1 >= end || is_trailing_mark(cells[i + 1])) return 0;
	while (k > start && is_one_of(cells[k - 1], ",609")) k--;
	return k - 2 >= start && cells[k - 1] == CELL_236 && cells[k - 2] == CELL_6;
}

/*
 * Writes "be" and the letter after it in letters where liblouis would read a
 * shortform: ⠆⠋ and ⠆⠎ at `cells[i]`, the first of a word or of its part after a
 * hyphen, with more letters after them. "beforehand" keeps its "before"
 * (`is_before_compound`), and ⠆⠎⠎ is "besides". "befriend" ⠆⠋⠗ holds the shortform
 * of "friend", with an ending or without, and "befringe" ⠆⠋⠗⠬⠑ doesn't. Returns the
 * cell to go on with, `i` when it wrote nothing.
 */
static int
spell_be(const widechar *cells, int i, int end, cell_list *out) {
	int after = i + 2;
	int stop = after;
	int is_shortform = 1;
	if (after >= end || cells[i] != CELL_23) return i;
	while (stop < end && cells[stop] != CELL_36) stop++;
	if (cells[i + 1] == letter_cell('f'))
		is_shortform = is_before_compound(cells, after, end);
	else if (cells[i + 1] == letter_cell('s'))
		is_shortform = cells[after] == letter_cell('s') && only_trailing_marks(cells, after + 1, stop);
	if (is_shortform || only_trailing_marks(cells, after, stop)) return i;
	put_letters(out, "be");
	if (cells[i + 1] == letter_cell('f') && cells[after] == letter_cell('r') &&
			(only_trailing_marks(cells, after + 1, stop) || is_one_of(cells[after + 1], "s$]") ||
					(cells[after + 1] == CELL_346 && only_trailing_marks(cells, after + 2, stop)))) {
		put_letters(out, "friend");
		return after + 1;
	}
	put_cell(out, cells[i + 1]);
	return after;
}

/* Whether `cell` stands for letters inside a word: an upper sign, "en" ⠢, or "in" ⠔. */
static int
is_letter_sign_inside(widechar cell) {
	return is_upper_sign(cell) || cell == CELL_26 || cell == CELL_35;
}

/*
 * Writes ⠋⠌ or ⠋⠗ at `cells[i]`, after other letters of the word whose letters begin at
 * `cells[lead]`, in letters, where liblouis reads the wrong one of a shortform and its letters:
 * - ⠋⠌ with more letters after it is "f" and "st", "beefsteak". A shortform keeps its
 *   meaning in a longer word (XVI.47.d), and "first" ends such a one, "headfirst".
 * - ⠋⠗ at the word's end, or before the endings that the shortform "friend" may have, which
 *   begin with no vowel (XVI.47.f), "girlfriends" and "unfriendly". No English word ends in
 *   these letters, but abbreviations do, "Cfr.", "S.Afr.", and "CFR": two letters stand right
 *   before it, and the word isn't in capitals.
 * Returns the cell to go on with, `i` when it wrote nothing.
 */
static int
spell_shortform_inside(const widechar *cells, int lead, int i, int end, cell_list *out) {
	static const char *const endings[] = {"s", "ly", "li", "%ip", ".s"};
	int after = i + 2;
	int is_friend;
	if (after > end || cells[i] != CELL_124 || i == lead || !(is_letter_sign_inside(cells[i - 1]) || cells[i - 1] == CELL_2)) return i;
	/* "ea" ⠂ is a letter sign before another one, "beefsteak" ⠃⠑⠑⠋⠌⠂⠅, and a comma at the word's end. */
	if (cells[i + 1] == CELL_34 && after < end &&
			(is_upper_sign(cells[after]) || (cells[after] == CELL_2 && after + 1 < end && is_upper_sign(cells[after + 1]))) &&
			!(cells[after] == letter_cell('s') && only_trailing_marks(cells, after + 1, end))) {
		put_letters(out, "fst");
		return after;
	}
	if (cells[i + 1] != letter_cell('r') || i - lead < 2 || !is_letter_sign_inside(cells[i - 2]) || (cells[lead] == CELL_6 && cells[lead + 1] == CELL_6)) return i;
	is_friend = only_trailing_marks(cells, after, end) || cells[after] == CELL_3 || cells[after] == CELL_36;
	for (size_t k = 0; !is_friend && k < sizeof endings / sizeof endings[0]; k++) {
		int stop = after + (int)strlen(endings[k]);
		is_friend = stop <= end && spells(cells, after, stop, endings[k]) && (k > 0 || stop == end || is_closing_mark(cells[stop]));
	}
	if (!is_friend) return i;
	put_letters(out, "friend");
	return after;
}

/*
 * Writes ⠡⠲ in letters, the word `cells[lead..end)` of `cells[0..n)`, where a number comes next: "Ch. 5" ⠠⠡⠲⠀⠼⠑ is the
 * abbreviation of "chapter", which has the contraction before a full stop (the manual, 13.2c), and liblouis reads
 * "Child." Returns 1 when it wrote the word, 0 when it did not.
 */
static int
spell_chapter(const widechar *cells, int start, int lead, int end, int n, cell_list *out) {
	if (end == n || !spells(cells, lead + (cells[lead] == CELL_6), end, "*4") || !is_number_at(cells, end + 1, n)) return 0;
	put_cells(out, cells, start, end - 2);
	put_letters(out, "ch4");
	return 1;
}

/* Whether the cells of `letters` (`letter_cell`) begin at `cells[from]`, before `end`. */
static int
begins_with(const widechar *cells, int from, int end, const char *letters) {
	int stop = from + (int)strlen(letters);
	return stop <= end && spells(cells, from, stop, letters);
}

/*
 * Writes the word that begins at `cells[i]` with its shortform in letters, when it is a longer word that liblouis's table
 * lacks: "afterthought" ⠁⠋⠹⠐⠳ would be read as "afthought", and "roundabout" ⠗⠨⠙⠁⠃ as "roundab". Books in both codes have
 * them (the manual, 11.3 to 11.5; British Braille, 8.7.2), and so has our own export in British braille (B282). They are
 * listed because the same cells begin or end other words, "Afghan", "aft", and "scab".
 * Returns the cell to go on with, `i` when it wrote nothing.
 */
static int
spell_compound(const widechar *cells, int i, int end, cell_list *out) {
	/* The cells before the shortform, its own, and those after it; none after it are the word's end, or its plural's. */
	static const struct {
		const char *before;
		const char *shortform;
		const char *after;
		const char *word;
	} compounds[] = {
			{"", "af", "bir?", "after"}, {"", "af", "burn", "after"}, {"", "af", "c>e", "after"},
			{"", "af", "clap", "after"}, {"", "af", "damp", "after"}, {"", "af", "deck", "after"},
			{"", "af", "gl[", "after"}, {"", "af", "gr", "after"}, {"", "af", "gu>d", "after"},
			{"", "af", "h\\rs", "after"}, {"", "af", "life", "after"}, {"", "af", "m>ket", "after"},
			{"", "af", "ma?", "after"}, {"", "af", "mo/", "after"}, {"", "af", "pa9", "after"},
			{"", "af", "p>ty", "after"}, {"", "af", "piece", "after"}, {"", "af", "%ave", "after"},
			{"", "af", "%ock", "after"}, {"", "af", "ta/e", "after"}, {"", "af", "?\"\\", "after"},
			{"", "af", "liv", "after"}, {"", "af", "sales", "after"}, {"", "af", "s*ool", "after"},
			{"", "af", "%[", "after"}, {"", "af", "sun", "after"}, {"", "af", "^w", "after"},
			{"", "af", "\"", "after"}, {"", "af", "_w", "after"}, {"\"h9", "af", "", "after"}, {"\"!9", "af", "", "after"}, {"\":", "af", "", "after"},
			{"mid", "afn", "", "afternoon"}, {"\"h", "ab", "", "about"}, {"\":", "ab", "", "about"},
			{"r.d", "ab", "", "about"}, {"gad", "ab", "", "about"}, {"knock", "ab", "", "about"},
			{"lay", "ab", "", "about"}, {"/ir", "ab", "", "about"}, {"walk", "ab", "", "about"},
			{"\"h9", "abv", "", "above"}, {"\"h9", "2f", "", "before"}, {"", "2h", "h&", "behind"},
			{"", "2l", "/airs", "below"}, {"purb", "l", "", "lind"}, {"dry", "gd", "s", "good"},
			{"col\\r", "bl", "", "blind"}, {"color", "bl", "", "blind"}, {"sn[", "bl", "", "blind"},
			{"feel", "gd", "", "good"}, {"bid", "gd", "", "good"}, {"hap", "gd", "", "good"},
			{"liv9", "gd", "", "good"}, {"os", "gd", "", "good"}, {"too", "gd", "", "good"},
			{"?oro", "gd", "", "good"}, {"?or\\<", "gd", "", "good"},
			{"", "m/", "a", "must"}, {"", "m/", "i", "must"}, {"", "m/", "s", "must"},
			{"", "s*", "like", "such"}, {"\"s", "s*", "", "such"},
			{"", "fr", ".s;s", "friend"}, {"", "imm", ";s", "immediate"}, {"", "ll", "ov]", "little"},
	};
	for (size_t k = 0; k < sizeof compounds / sizeof compounds[0]; k++) {
		int at = i + (int)strlen(compounds[k].before);
		int after = at + (int)strlen(compounds[k].shortform);
		int stop = after < end && cells[after] == letter_cell('s') ? after + 1 : after;
		if (!begins_with(cells, i, end, compounds[k].before) || !begins_with(cells, at, end, compounds[k].shortform)) continue;
		if (compounds[k].after[0] == '\0' ? !only_trailing_marks(cells, stop, end) && !begins_with(cells, stop, end, "'s") :
				!begins_with(cells, after, end, compounds[k].after))
			continue;
		put_cells(out, cells, i, at);
		put_letters(out, compounds[k].word);
		return after;
	}
	return i;
}

/*
 * Writes the letters at `cells[i]`, before `end`, with a cell of our own among them that reads as nothing, where
 * liblouis's table would read them as a shortform though more letters follow: "armchair" ⠜⠍⠡⠁⠊⠗ as "armuchair",
 * "Lloyd" ⠠⠇⠇⠕⠽⠙ as "Littleoyd", and "broadcloth" as "broadeclareoth". `begins` says whether a word, or its part after
 * a hyphen, begins there. Returns the cell to go on with, `i` when it wrote nothing.
 */
static int
part_letters(const widechar *cells, int i, int end, int begins, cell_list *out) {
	/* The letters, how many of them stand before our cell, whether they are the word's first (1), are not (0), or may be
	   either (-1), and the cells that must follow; none are any letter or sign of letters. */
	static const struct {
		const char *letters;
		int before;
		int is_first;
		const char *next;
	} lookalikes[] = {
			{"m*", 1, 0, ""}, {"p]h", 1, -1, ""}, {"tgr", 1, 0, ""}, {"dcl", 1, 0, "aeio"}, {"ll", 1, 1, "aeiouy&>\\["},
			{"turnab", 5, -1, ""},
	};
	/* "Littleover", a town. */
	if (begins_with(cells, i, end, "llov]")) return i;
	/* The full stop of "Omaha." ⠠⠕⠍⠁⠓⠁⠲, which the table reads as in "haddock": "dd" never ends a word (EBAE XIII §42). */
	if (begins_with(cells, i, end, "ha4") && only_trailing_marks(cells, i + 2, end)) {
		put_cells(out, cells, i, i + 2);
		put_cell(out, OWN_DOTS);
		return i + 2;
	}
	for (size_t k = 0; k < sizeof lookalikes / sizeof lookalikes[0]; k++) {
		int after = i + (int)strlen(lookalikes[k].letters);
		if (after >= end || (lookalikes[k].is_first == !begins && lookalikes[k].is_first >= 0) || !begins_with(cells, i, end, lookalikes[k].letters)) continue;
		/* ⠂ is "ea" before more letters, "superheat", and the comma of "perhaps," else. */
		if (lookalikes[k].next[0] == '\0' ? !is_letter_sign_inside(cells[after]) && (cells[after] != CELL_2 || only_trailing_marks(cells, after, end)) : !is_one_of(cells[after], lookalikes[k].next))
			continue;
		put_cells(out, cells, i, i + lookalikes[k].before);
		put_cell(out, OWN_DOTS);
		put_cells(out, cells, i + lookalikes[k].before, after);
		return after;
	}
	return i;
}

/*
 * Writes `cells[lead..end)`, a word that no other fix took, with the rest of
 * the fixes: "be" and a letter where the word or its part after a hyphen begins,
 * with a capital sign or without (`spell_be`), and a longer word with a shortform
 * there (`spell_compound`); a contraction before an apostrophe
 * (`spell_before_apostrophe`); each "be" after a parenthesis
 * (`spell_be_after_bracket`); "first" and "friend" inside a word
 * (`spell_shortform_inside`); letters that look like another shortform
 * (`part_letters`); and each "ing" ⠬ after the word's first cell and
 * before a hyphen ⠤, spelled out.
 */
static void
spell_inside_word(const widechar *cells, int start, int lead, int end, int has_letter_sign, cell_list *out) {
	int i = lead;
	/* The apostrophe after a contraction that was spelled out. */
	int spelled = -1;
	/* ⠸ is more often the first cell of a contraction, "world" ⠸⠺ or "many" ⠸⠍,
	   than a sign of emphasis. */
	int after_456 = lead > start && cells[lead - 1] == CELL_456;
	/* Where the word begins, or the one after a joined "to", "into", or "by", "to
	   befall" ⠖⠆⠋. */
	int first = lead;
	/* Whether the word, or its part after a hyphen or a dash, begins at `cells[i]`,
	   capital signs and marks before it aside. */
	int begins = 0;
	/* Whether a bracket ⠶ or ⠠⠶ stands before the word's letters. */
	int has_bracket = 0;
	for (int k = start; k < end && !is_upper_sign(cells[k]); k++) has_bracket = has_bracket || cells[k] == CELL_2356;
	put_cells(out, cells, start, lead);
	while (i < end) {
		int next = i;
		int joined;
		begins = i == first || cells[i - 1] == CELL_36 || (begins && is_one_of(cells[i - 1], ",.78"));
		joined = begins ? joined_word(cells, i, end) : 0;
		if (joined > 0) {
			put_cells(out, cells, i, i + joined);
			first = i += joined;
			continue;
		}
		if (begins) next = spell_compound(cells, i, end, out);
		if (begins && next == i) next = spell_be(cells, i, end, out);
		if (next == i && begins && has_letter_sign && !after_456)
			next = spelled = spell_before_apostrophe(cells, i, end, out);
		if (next == i && has_letter_sign) next = put_capital_ending(cells, lead, i, end, i == spelled, out);
		if (next == i) next = spell_be_after_bracket(cells, start, i, end, out);
		if (next == i) next = spell_shortform_inside(cells, lead, i, end, out);
		if (next == i) next = part_letters(cells, i, end, begins, out);
		/* "complainin'" ⠔⠔⠄, where two ⠔ are an asterisk. */
		if (next == i && i > lead && is_upper_sign(cells[i - 1]) && begins_with(cells, i, end, "99'")) {
			put_letters(out, "in");
			next = i + 1;
		}
		if (next > i) {
			i = next;
			continue;
		}
		/* "egg's" ⠑⠶⠄⠎ is no "e]s" with no bracket open: "gg" is spelled out. */
		if (cells[i] == CELL_2356 && i > lead && is_upper_sign(cells[i - 1]) && spells(cells, i, i + 3 < end ? i + 3 : end, "7's") && !has_bracket) {
			put_letters(out, "gg");
			i++;
		}
		/* "a.m.'s" ⠲⠄⠎: after a mark ⠎ is the ending, and no "so". "IDs" ⠠⠠⠊⠙⠠⠄⠎ has the end of capitals. */
		if (has_letter_sign && cells[i] == CELL_3 && i > lead && !is_upper_sign(cells[i - 1]) && cells[i - 1] != CELL_6 && i + 1 < end &&
				cells[i + 1] == letter_cell('s') && only_trailing_marks(cells, i + 2, end)) {
			put_cell(out, CELL_3);
			put_cell(out, CELL_56);
			put_cell(out, cells[i + 1]);
			i += 2;
			continue;
		}
		/* "coming-out" ⠤⠬⠤ begins with "com", which is a leading mark too. */
		if (cells[i] == CELL_346 && (i > lead || (i > start && cells[i - 1] == CELL_36)) && cells[i - 1] != CELL_6 &&
				i + 1 < end && cells[i + 1] == CELL_36)
			put_letters(out, "ing");
		else if (is_com_after_single_quote(cells, start, i, end))
			put_letters(out, "com");
		else
			put_cell(out, cells[i]);
		i++;
	}
}

/*
 * Whether the word `cells[start..end)` has any cell in computer braille,
 * which EBAE brackets with ⠸⠬ (begin) and ⠸⠱ (end): it begins inside it, or
 * holds an indicator. Updates `*in_computer` to the state after the word.
 */
static int
touches_computer_braille(const widechar *cells, int start, int end, int *in_computer) {
	int touched = *in_computer;
	for (int k = start; k + 1 < end; k++) {
		if (cells[k] != CELL_456) continue;
		if (cells[k + 1] == CELL_346) {
			*in_computer = 1;
			touched = 1;
		} else if (cells[k + 1] == CELL_156) {
			*in_computer = 0;
			touched = 1;
		}
	}
	return touched;
}

/* How many parts of a word a stammer goes on for at most, "s-s-s-super". Each part of a line of them looks that far ahead. */
enum { MOST_STAMMERS = 8 };

/*
 * A part of a word between hyphens, `cells[at..end)`: its first cell after its signs ⠰ and
 * ⠠, `first`, and whether it is one letter, or "ch", "sh", "st", "th", or "wh", in one cell,
 * with 's after it or without.
 */
typedef struct {
	int at;
	int first;
	int end;
	int is_one;
} spoken_part;

/* The part that begins at `cells[at]`, in a word that ends at `stop`. */
static spoken_part
part_at(const widechar *cells, int at, int stop) {
	spoken_part part = {at, at, at, 0};
	int end;
	while (part.end < stop && cells[part.end] != CELL_36) part.end++;
	while (part.first < part.end && (cells[part.first] == CELL_56 || cells[part.first] == CELL_6)) part.first++;
	end = part.end - part.first == 3 && spells(cells, part.first + 1, part.end, "'s") ? part.end - 2 : part.end;
	part.is_one = end == part.first + 1 && (is_letter_cell(cells[part.first]) || is_one_of(cells[part.first], "*%/?:"));
	return part;
}

/*
 * Whether the one letter `part` is a stammer before the next part, which begins with the
 * same cell: "w-will" ⠺⠤⠺⠊⠇⠇, "s-s-super". "so-so" ⠎⠤⠎ is none, nor are "go-getter",
 * the compounds of "people", "have-his-carcase", "taken-from-files", and "still-standing"
 * ⠌⠤⠌⠯⠬ without more of the kind before it, but "st-still" is one, whose "still" is spelled out.
 */
static int
is_stammer_part(const widechar *cells, int start, spoken_part part, int stop) {
	static const char *const compounds[] = {"gett", "pl1s]", "pl1s+", "p]son", "p[]", "his-"};
	int is_first = part.at == start;
	/* Before it is its like alone. */
	if (!is_first && !(cells[part.at - 2] == cells[part.first] && (part.at - 2 == start || is_one_of(cells[part.at - 3], "-,;")))) return 0;
	for (int parts = 0; parts < MOST_STAMMERS && part.end + 1 < stop; parts++) {
		spoken_part next = part_at(cells, part.end + 1, stop);
		if (next.first == next.end || cells[next.first] != cells[part.first]) return 0;
		if (next.end > next.first + 1) {
			for (size_t k = 0; k < sizeof compounds / sizeof compounds[0]; k++) {
				int length = (int)strlen(compounds[k]);
				if (next.first + length <= stop && spells(cells, next.first, next.first + length, compounds[k])) return 0;
			}
			return cells[part.first] != CELL_34 || !is_first || parts > 0 || spells(cells, next.first, next.end, "/ill");
		}
		part = next;
	}
	return 0;
}

/*
 * Whether `part`, two letters or more, is a stammer before the last part of its word, which begins with the same letters and
 * has a vowel among them or right after them (Rule II.13.a; British 8.13): liblouis read the letters as their shortform,
 * "Bl-blood" ⠠⠃⠇⠤⠃⠇⠕⠕⠙ as "Blind-blood" (B338). "Him-himself" and "friend-friendly" are words twice (Rule XVI.47.f).
 */
static int
is_stammered_shortform(const widechar *cells, spoken_part part, int stop) {
	int length = part.end - part.first;
	spoken_part next = part;
	for (int k = part.first; k < part.end; k++)
		if (!is_letter_cell(cells[k])) return 0;
	for (int parts = 0; parts < MOST_STAMMERS && length > 1 && next.end < stop; parts++) {
		next = part_at(cells, next.end + 1, stop);
		if (!has_cells(cells, next.first, next.end, cells + part.first, length)) return 0;
		if (next.end == next.first + length) continue;
		for (int k = next.first; k <= next.first + length; k++)
			if (is_one_of(cells[k], "aeiou$5]9\\[>1.")) return next.end == stop;
		return 0;
	}
	return 0;
}

/*
 * Whether the word `cells[start..stop)` is spelled, "s-t-o-p" ⠎⠤⠞⠤⠕⠤⠏ or "N-B-C": three
 * parts or more, a letter each, and not all the same. "As-you-like-it" ⠵⠤⠽⠤⠇⠤⠭ is none,
 * nor the few other phrases that have a sign alone for each word.
 */
static int
is_spelled_word(const widechar *cells, int start, int stop) {
	/* "As you like it", "do as you like", "just like that", and "will I do". */
	static const char *const phrases[] = {"zylx", "dzyl", "jlt", "wid"};
	enum { LONGEST_PHRASE = 4 };
	widechar letters[LONGEST_PHRASE];
	int parts = 0;
	int is_repeated = 1;
	for (int at = start; at < stop; parts++) {
		spoken_part part = part_at(cells, at, stop);
		if (!part.is_one || !is_letter_cell(cells[part.first])) return 0;
		if (parts < LONGEST_PHRASE) letters[parts] = cells[part.first];
		is_repeated = is_repeated && cells[part.first] == letters[0];
		at = part.end + 1;
	}
	return parts > 2 && !is_repeated &&
			(parts > LONGEST_PHRASE || !spells_one_of(letters, 0, parts, phrases, sizeof phrases / sizeof phrases[0]));
}

/* The letter that a part ends with whose last cell is `cell`: itself, or the last one of a contraction, r for "er" ⠻. */
static widechar
last_letter(widechar cell) {
	static const char last[][3] = {"*h", "%h", "?h", ":h", "<h", ")h", "]r", ">r", "=r", "5n", "9n", "\\u", "$d", "&d", "/t", "+g", "[w", "(f", "!e", "#e"};
	for (size_t k = 0; k < sizeof last / sizeof last[0]; k++)
		if (cell == letter_cell(last[k][0])) return letter_cell(last[k][1]);
	return cell;
}

/*
 * Writes the letters of `part` up to `cells[stop]` as cells of TextMouth's own, which are letters wherever they stand, in place of
 * its signs: a capital after one capital sign, and all capitals after two. An apostrophe among them stays. A single quotation mark
 * before them, and before a sign for italics, becomes such a cell too, for liblouis reads its ⠦ and a letter of this kind as "his".
 */
static void
put_own_letters(const widechar *cells, spoken_part part, int stop, cell_list *out) {
	static const widechar single_quote[] = {CELL_6, CELL_236};
	int capitals = 0;
	/* Where the quotation mark would end. */
	int at = out->count;
	while (at > 2 && (out->cells[at - 1] == CELL_46 || out->cells[at - 1] == ITALIC_BEGINS)) at--;
	if (at > 1 && has_cells(out->cells, at - 2, at, single_quote, 2)) {
		out->cells[at - 2] = CELL_6 | OWN_DOTS;
		memmove(out->cells + at - 1, out->cells + at, (size_t)(out->count - at) * sizeof(widechar));
		out->count--;
	}
	for (int k = part.at; k < part.first; k++) capitals += cells[k] == CELL_6;
	for (int k = part.first; k < stop; k++) put_cell(out, cells[k] == CELL_3 ? CELL_3 : cells[k] | (capitals > (k > part.first) ? D7 : D8));
}

/*
 * Writes the word `cells[start..stop)`, which has no dash or slash, for `spell_stammers`: the parts
 * that are letters in letters, "th" for ⠹. A letter becomes a cell of TextMouth's own, as in
 * computer braille, for ⠰ would reach over the hyphen, "c-could" as "c-cd".
 */
static void
spell_parts(const widechar *cells, int start, int stop, cell_list *out) {
	int is_spelled = is_spelled_word(cells, start, stop);
	/* The letter that the part before ends with, blank after a word sign; whether that part was a letter; and whether
	   it was drawn out, "we-e-ek", as all single letters after it are then, "hel-l-l-p". */
	widechar last = CELL_BLANK;
	int was_letters = 0;
	int is_drawn_out = 0;
	for (int at = start; at < stop;) {
		spoken_part part = part_at(cells, at, stop);
		spoken_part next = part_at(cells, part.end < stop ? part.end + 1 : stop, stop);
		widechar cell = part.first < part.end ? cells[part.first] : CELL_BLANK;
		const char *digraph = part.is_one ? digraph_letters(cell) : NULL;
		int is_letters;
		/* Where the cells begin that stay. */
		int rest = part.at;
		is_drawn_out = part.is_one && (is_drawn_out || (last == cell && (was_letters || (next.first < next.end && cells[next.first] == cell))));
		is_letters = part.is_one && cells[part.at] != CELL_56 && (is_spelled || is_drawn_out || is_stammer_part(cells, start, part, stop) ||
				/* "Sh-h-h" */
				(digraph != NULL && next.is_one && cells[next.first] == letter_cell('h')));
		if (digraph != NULL && is_letters) {
			put_cells(out, cells, part.at, part.first);
			put_letters(out, digraph);
			rest = part.first + 1;
		} else if (is_letters || is_stammered_shortform(cells, part, stop)) {
			rest = is_letters ? part.first + 1 : part.end;
			put_own_letters(cells, part, rest, out);
		}
		last = part.first == part.end || (part.is_one && !is_letters) ? CELL_BLANK : last_letter(cells[part.end - 1]);
		was_letters = is_letters;
		at = part.end < stop ? part.end + 1 : stop;
		put_cells(out, cells, rest, at);
	}
}

/*
 * Writes the word `cells[start..end)` with the letters of its stammer, its hesitation, or
 * its spelling as letters, which have no letter sign in EBAE (Rule II.13; the manual, 12.5
 * and 12.6b): liblouis read "w-will" ⠺⠤⠺⠊⠇⠇ as "will-will", "th-these" as "this-these",
 * "we-e-ek" as "we-every-ek", and "s-t-o-p" as "so-that-o-people" (B219).
 */
static void
spell_stammers(const widechar *cells, int start, int end, int n, int has_letter_sign, cell_list *out) {
	static const widechar square_bracket[] = {CELL_6, CELL_2356};
	static const widechar dash[] = {CELL_36, CELL_36};
	static const widechar slash[] = {CELL_456, CELL_34};
	(void)n;
	for (int at = start; has_letter_sign && at < end; start = at) {
		int stop;
		int next;
		at = skip_opening_marks(cells, at, end);
		/* ⠸ before a letter is a part of its word, "world-wide" ⠸⠺⠤⠺⠊⠙⠑, "many-minded", and "had-his". */
		if (at > start && cells[at - 1] == CELL_456) at--;
		if (has_cells(cells, at, end, square_bracket, 2)) at += 2;
		at += joined_word(cells, at, end);
		for (next = at; next < end && !has_cells(cells, next, end, dash, 2) && !has_cells(cells, next, end, slash, 2); next++) {}
		for (stop = next; stop > at && is_closing_mark(cells[stop - 1]); stop--) {}
		put_cells(out, cells, start, at);
		spell_parts(cells, at, stop, out);
		at = next < end ? next + 2 : end;
		while (at < end && cells[at] == CELL_36) at++;
		put_cells(out, cells, stop, at);
	}
	put_cells(out, cells, start, end);
}

/*
 * Whether the apostrophe after the word that begins at `cells[start]`, after the marks that open it, of `cells[0..n)`, may be the mark that ends a
 * quotation: ⠠⠦ is before it, or an apostrophe and a capitalized word, with no ⠴⠄ since, nor after it before the next
 * ⠠⠦. TextMouth 0.6.12 wrote closing single quotation marks and typed ones as apostrophes in American braille.
 */
static int
may_be_quoted(const widechar *cells, int start, int n) {
	enum { REACH = 1000 };
	for (int i = start; i + 1 < n && i - start < REACH && !(cells[i] == CELL_6 && cells[i + 1] == CELL_236); i++)
		if (cells[i] == CELL_356 && cells[i + 1] == CELL_3) return 0;
	for (int i = start; i > 0 && start - i < REACH; i--) {
		if (cells[i] == CELL_3 && cells[i - 1] == CELL_356) return 0;
		if (cells[i] == CELL_236 && cells[i - 1] == CELL_6) return 1;
		if (i < start && cells[i] == CELL_6 && cells[i - 1] == CELL_3 && cells[i + 2] != CELL_BLANK &&
				(i < 2 || cells[i - 2] == CELL_BLANK || is_leading_mark(cells[i - 2]))) return 1;
	}
	return 0;
}

/*
 * Where the letter begins, with its capital sign, that is the whole word `cells[start..end)` but for its
 * marks and an apostrophe on one side or both, "get t' it", "'e", and "rock 'n' roll"; -1 for any other word.
 * It is no word sign: those "may be used when followed by the apostrophe only in the familiar word
 * combinations", as "it's", and "should not be used after the apostrophe" (Rule XI.36.b), and the letter has
 * no letter sign (Rule II.12.b(4)). liblouis read "get that' it", "'every", "rock 'not' roll", and "O' course". A
 * letter that may have a quotation mark beside it stays a word (`may_be_quoted`): "'let me have it'" and "'It is.'",
 * but "a", "i", and "o" are no word signs. The marks that open the word end at `cells[lead]`.
 */
static int
letter_beside_apostrophe(const widechar *cells, int start, int lead, int end, int n) {
	int has_before = lead < end && cells[lead] == CELL_3;
	int sign = has_before ? lead + 1 : lead + joined_word(cells, lead, end);
	int letter = sign < end && cells[sign] == CELL_6 ? sign + 1 : sign;
	/* One, and not the three of an ellipsis, "so..." */
	int has_after = letter + 1 < end && cells[letter + 1] == CELL_3 && !(letter + 2 < end && cells[letter + 2] == CELL_3);
	int is_letter;
	/* ⠸ makes a word sign of the letter, "had". */
	if (letter >= end || !is_letter_cell(cells[letter]) || !only_trailing_marks(cells, letter + 1, end) ||
			(lead > start && cells[lead - 1] == CELL_456)) return -1;
	if (has_before && has_after)
		is_letter = is_one_of(cells[letter], "aeino");
	else if (has_before)
		is_letter = letter == sign || cells[letter] == letter_cell('e');
	else
		is_letter = has_after && (is_one_of(cells[letter], "aio") || !may_be_quoted(cells, lead, n));
	return is_letter ? sign : -1;
}

/*
 * Where the last letter of the word `cells[start..end)` is, when only an apostrophe parts it from the others and only
 * marks follow it, "capt'n" and "gen'l'm'n", which is no word sign either (Rule XI.36.b): liblouis read "capt'not".
 * -1 for any other word, for "'s", "'d", "'m", and "'t", which it reads right, for "o'c", "o'clock", for "d'you" and
 * "cur'us" as TextMouth 0.6.12 wrote them, ⠙⠄⠽ and ⠉⠥⠗⠄⠥, and for a word in capitals, which ⠰ would end.
 */
static int
letter_after_apostrophe(const widechar *cells, int start, int end) {
	int at = end - 1;
	while (at > start && is_closing_mark(cells[at])) at--;
	if (at < start + 2 || !is_letter_cell(cells[at]) || cells[at - 1] != CELL_3 || !is_upper_sign(cells[at - 2]) ||
			is_one_of(cells[at], "sdmtu") || (cells[start] == CELL_6 && cells[start + 1] == CELL_6)) return -1;
	return (cells[at] == letter_cell('c') && cells[at - 2] == letter_cell('o')) || (cells[at] == letter_cell('y') && cells[at - 2] == letter_cell('d')) ? -1 : at;
}

/*
 * Rewrites the cells of one word, `cells[start..end)` of `cells[0..n)`, or of the part of
 * one that `fix_ebae_word` gives it, with the first fix that fits it (the header comment above).
 */
static void
fix_ebae_part(const widechar *cells, int start, int end, int n, int has_letter_sign, cell_list *out) {
	int lead = start;
	int letter;
	int is_letter;
	int last;
	while (lead < end && is_word_opener(cells, lead, end)) lead++;
	letter = has_letter_sign ? letter_beside_apostrophe(cells, start, lead, end, n) : -1;
	last = letter < 0 && has_letter_sign ? letter_after_apostrophe(cells, lead, end) : -1;
	if (last >= 0) {
		/* ⠰ would make letters of the signs before it, "this'n" ⠹⠄⠝. One letter before it is no word sign either: "y'r". */
		int first = lead + (cells[lead] == CELL_6);
		if (first == last - 2 && is_letter_cell(cells[first])) {
			put_cells(out, cells, start, lead);
			put_cell(out, cells[first] | (first > lead ? D7 : D8));
			put_cell(out, CELL_3);
		} else {
			put_cells(out, cells, start, last);
		}
		put_cell(out, cells[last] | D8);
		put_cells(out, cells, last + 1, end);
		return;
	}
	is_letter = letter >= 0;
	if (!is_letter) {
		if (split_word_signs(cells, start, lead, end, out)) return;
		letter = lead + joined_word(cells, lead, end);
		is_letter = has_letter_sign && !(lead > start && cells[lead - 1] == CELL_456) &&
				(is_initial(cells, start, lead, letter, end, n) || (lead == start && is_numeral(cells, start, end, n)));
	}
	if (is_letter) {
		put_cells(out, cells, start, letter);
		put_cell(out, CELL_56);
		put_cells(out, cells, letter, end);
		return;
	}
	if (spell_still(cells, start, lead, end, n, out) || spell_chapter(cells, start, lead, end, n, out)) return;
	spell_inside_word(cells, start, lead, end, has_letter_sign, out);
}

/* A letter beside an apostrophe or joined word signs ("us--with a friend")
   must be read on their own side of a dash. */
static int
needs_own_part(const widechar *cells, int start, int end, int n) {
	int lead = start;
	while (lead < end && is_word_opener(cells, lead, end)) lead++;
	return word_signs_end(cells, lead, end) || letter_beside_apostrophe(cells, start, lead, end, n) >= 0 ||
			letter_after_apostrophe(cells, lead, end) >= 0;
}

/*
 * Writes a word between two asterisks ⠔⠔ or underscores ⠸, "*good*" and "_much_", print's way to show italics in plain text,
 * with a gap (`own_cell_at`) between them and the word, which is read as if it stood alone; liblouis read "*gd*" and "manych_".
 * Returns whether `cells[start..end)` of `cells[0..n)` is one.
 */
static int
fix_word_between_marks(const widechar *cells, int start, int end, int n, int has_letter_sign, cell_list *out) {
	static const widechar gap[] = {CELL(OWN_DOTS), CELL_BLANK};
	static const widechar asterisk[] = {CELL_35, CELL_35};
	int length = cells[start] == CELL_456 ? 1 : has_cells(cells, start, end, asterisk, 2) ? 2 : 0;
	int stop = end;
	/* ⠔ is no closing mark, nor is ⠸. */
	while (stop > start && is_closing_mark(cells[stop - 1])) stop--;
	stop -= length;
	if (length == 0 || stop <= start + length || !has_cells(cells, stop, end, cells + start, length)) return 0;
	if (!is_upper_sign(cells[start + length]) && cells[start + length] != CELL_6) return 0;
	put_cells(out, cells, start, start + length);
	put_cells(out, gap, 0, 2);
	fix_ebae_part(cells, start + length, stop, n, has_letter_sign, out);
	put_cells(out, gap, 0, 2);
	put_cells(out, cells, stop, end);
	return 1;
}

/*
 * Rewrites the cells of one word, `cells[start..end)` of `cells[0..n)`, all that is between two blanks. A dash with such a
 * part on either side, "gen'l'm'n--he" and "Sh!--d' you", divides it in two (`fix_ebae_part`), as the blanks of a book's
 * own dashes would.
 */
static void
fix_ebae_word(const widechar *cells, int start, int end, int n, int has_letter_sign, cell_list *out) {
	static const widechar dash[] = {CELL_36, CELL_36};
	int next;
	if (fix_word_between_marks(cells, start, end, n, has_letter_sign, out)) return;
	for (int at = start + 1; has_letter_sign && at + 2 < end; at = next) {
		int stop;
		next = at + 1;
		if (!has_cells(cells, at, end, dash, 2)) continue;
		while (next < end && cells[next] == CELL_36) next++;
		for (stop = next; stop < end && !has_cells(cells, stop, end, dash, 2); stop++) {}
		if (needs_own_part(cells, start, at, n)) {
			fix_ebae_part(cells, start, at, n, has_letter_sign, out);
			put_cells(out, cells, at, next);
			start = next;
		} else if (needs_own_part(cells, next, stop, n)) {
			/* With the dash, before which "ing" is spelled. */
			fix_ebae_part(cells, start, next, n, has_letter_sign, out);
			start = next;
		}
	}
	if (start < end) fix_ebae_part(cells, start, end, n, has_letter_sign, out);
}

/* Whether ⠠⠠ and a letter stand at `cells[at]`, before `end`. */
static int
is_in_capitals(const widechar *cells, int at, int end) {
	return at + 2 < end && cells[at] == CELL_6 && cells[at + 1] == CELL_6;
}

/* What a word says about its neighbours' capitals, for `is_among_capitals`. */
enum { WORD_IN_CAPITALS, WORD_IN_LOWERCASE, WORD_OF_EITHER };

/* Which of these the word `cells[at..end)` is: a number, a mark, "A", and "I" tell nothing. */
static int
word_capitals(const widechar *cells, int at, int end) {
	at = skip_opening_marks(cells, at, end);
	while (end > at && is_closing_mark(cells[end - 1])) end--;
	if (is_in_capitals(cells, at, end)) return WORD_IN_CAPITALS;
	if (end == at || cells[at] == CELL_3456 || (cells[at] == CELL_6 && end == at + 2 && is_one_of(cells[at + 1], "ai"))) return WORD_OF_EITHER;
	return WORD_IN_LOWERCASE;
}

/*
 * Whether the word `cells[start..end)` of `cells[0..n)`, which is in capitals, stands
 * among others that are: two of them, or one in a text or a sentence with no lowercase, as
 * "KING'S CROSS" is, and "A WOMAN'S VOICE." before what she says; or whether it is all of the text, as
 * a heading may be. It looks at four words on each side.
 */
static int
is_among_capitals(const widechar *cells, int start, int end, int n) {
	enum { REACH = 4 };
	int count = 0;
	int has_lowercase = 0;
	/* Not "CD's" after a letter sign, ⠰⠠⠠⠉⠙⠄⠎, which is an abbreviation. */
	int is_alone = cells[start] != CELL_56;
	/* The first two of the sentence alone. */
	int in_sentence = 0;
	int is_lowercase_sentence = 0;
	for (int side = -1; side <= 1; side += 2) {
		int first = start;
		int last = end;
		int is_other_sentence = 0;
		for (int k = 0; k < REACH; k++) {
			int kind;
			if (side > 0) is_other_sentence = is_other_sentence || ends_sentence(cells, first, last);
			if (side < 0) {
				for (last = first; last > 0 && cells[last - 1] == CELL_BLANK; last--) {}
				for (first = last; first > 0 && cells[first - 1] != CELL_BLANK; first--) {}
			} else {
				for (first = last; first < n && cells[first] == CELL_BLANK; first++) {}
				for (last = first; last < n && cells[last] != CELL_BLANK; last++) {}
			}
			if (first == last) break;
			is_alone = 0;
			kind = word_capitals(cells, first, last);
			count += kind == WORD_IN_CAPITALS;
			has_lowercase = has_lowercase || kind == WORD_IN_LOWERCASE;
			if (side < 0) is_other_sentence = is_other_sentence || ends_sentence(cells, first, last);
			in_sentence += !is_other_sentence && kind == WORD_IN_CAPITALS;
			is_lowercase_sentence = is_lowercase_sentence || (!is_other_sentence && kind == WORD_IN_LOWERCASE);
			if (kind == WORD_IN_LOWERCASE) break;
		}
	}
	return is_alone || count > (has_lowercase ? 1 : 0) || (in_sentence > 0 && !is_lowercase_sentence);
}

/*
 * Whether the ending `cells[i..stop)` after the apostrophe of a word in capitals
 * is in lowercase, "GI's" and "OK'd" (the manual, 15.8), and not in capitals,
 * "KING'S", for both are the same cells: it is 's, 'd, or 'ers, what stands
 * from `cells[letters]` to the apostrophe is several letters, not the one of
 * "I'D" or a word with a contraction, "KING'S" ⠠⠠⠅⠬⠄⠎, and the words around it are
 * not in capitals (`is_among_capitals`).
 */
static int
is_lowercase_ending(const widechar *cells, int start, int letters, int i, int stop, int end, int n) {
	int last_mark = stop;
	while (last_mark > i && is_closing_mark(cells[last_mark - 1])) last_mark--;
	for (int k = letters; k < i - 1; k++)
		if (!is_letter_cell(cells[k]) && cells[k] != CELL_36) return 0;
	if (i - 1 - letters < 2 || !only_trailing_marks(cells, stop, end) || is_among_capitals(cells, start, end, n)) return 0;
	return spells(cells, i, last_mark, "s") || spells(cells, i, last_mark, "d") || spells(cells, i, last_mark, "]s") ||
			spells(cells, i, last_mark, "ers");
}

/*
 * Writes the word `cells[start..end)` of `cells[0..n)` with a capital sign after
 * each hyphen and apostrophe that ⠠⠠ holds over, as liblouis writes and reads
 * capitals. The sign "should not be repeated after the hyphen or apostrophe"
 * (Rule II.9.b), and liblouis read "SELF-MADE" ⠠⠠⠎⠑⠇⠋⠤⠍⠁⠙⠑ as "SELF-made" and
 * "O'CONNOR" as "O'connor" (B219). Another capital sign ends it, "NYU-Albany"
 * ⠠⠠⠝⠽⠥⠤⠠⠁⠇⠃⠁⠝⠽ (the manual, 13.2a), and so do ⠠⠄ (Rule II.11), a dash, a slash
 * (15.9), a number, and a bracket before an apostrophe, "(UK)'s". The ⠰ of
 * "CD-ROM" ⠰⠠⠠⠉⠙⠤⠗⠕⠍ goes after ⠠⠠, for before it liblouis read "Cd", and so does
 * that of "BA'AL-ZEBUB" ⠠⠠⠃⠁⠄⠰⠁⠇⠤⠵⠑⠃⠥⠃. The ⠠⠄ before
 * a hyphen, "DO-ing" ⠠⠠⠙⠕⠠⠄⠤, is left out: liblouis's capitals end at the hyphen, and
 * it read no wordsign before ⠠⠄, "US-led" ⠠⠠⠥⠠⠄⠤ as "U-led".
 */
static void
repeat_capitals(const widechar *cells, int start, int end, int n, int flag, cell_list *out) {
	/* The first letter that ⠠⠠ stands before, where it holds; otherwise 0. */
	int letters = 0;
	(void)flag;
	for (int i = start; i < end; i++) {
		int part = i + 1;
		int stop, length;
		if (cells[i] == CELL_56 && is_in_capitals(cells, part, end)) {
			put_cells(out, cells, part, part + 2);
			put_cell(out, CELL_56);
			letters = part + 2;
			i = letters - 1;
			continue;
		}
		if (letters > 0 && i > letters && cells[i] == CELL_6 && part + 1 < end && cells[part] == CELL_3 && cells[part + 1] == CELL_36) {
			letters = 0;
			i = part;
			continue;
		}
		put_cell(out, cells[i]);
		if (cells[i] == CELL_6 && part < end) {
			/* ⠠⠝ and ⠠⠽ after a letter are "ation" and "ally". */
			int is_ending = letters > 0 && i > letters && is_upper_sign(cells[i - 1]) && is_one_of(cells[part], "ny");
			if (!is_ending) letters = cells[part] == CELL_6 ? part + 1 : 0;
			put_cell(out, cells[++i]);
			continue;
		}
		if (cells[i] == CELL_3456 || (cells[i] == CELL_456 && part < end && cells[part] == CELL_34)) letters = 0;
		if (cells[i] == CELL_3 && i > start && cells[i - 1] == CELL_2356 && cells[start] == CELL_2356) letters = 0;
		if (letters == 0 || i == letters || (cells[i] != CELL_36 && cells[i] != CELL_3)) continue;
		if (part < end && cells[part] == CELL_56 && !is_in_capitals(cells, part + 1, end)) put_cell(out, cells[part++]);
		i = part - 1;
		if (part >= end || cells[part] == CELL_6 || cells[part] == CELL_56) continue;
		for (stop = part; stop < end && cells[stop] != CELL_36 && cells[stop] != CELL_3; stop++) {}
		for (length = stop - part; length > 0 && is_closing_mark(cells[part + length - 1]); length--) {}
		if (length == 0) {
			if (cells[part] == CELL_36) letters = 0;
		} else if (cells[i] == CELL_3 && is_lowercase_ending(cells, start, letters, part, stop, end, n)) {
			letters = 0;
		} else {
			int is_signed = cells[i] == CELL_56 && length > 1;
			out->count -= is_signed;
			/* One letter after a hyphen, with no ⠰, is a word, "SO-SO" ⠠⠠⠎⠤⠎. */
			put_cell(out, CELL_6);
			if (length > 1 || !is_letter_cell(cells[part]) || cells[i] == CELL_36) put_cell(out, CELL_6);
			if (is_signed) put_cell(out, CELL_56);
		}
	}
}

/*
 * Whether the reach of a letter sign ends before the part of a word at `cells[at]`, after a hyphen or a dash and before `end`:
 * a letter there has a sign of its own. It goes on over letters drawn out, which have none (Rule II.13.b), "we-l-l" ⠰⠇⠤⠇, over
 * capitals after a hyphen, whose sign may be TextMouth's: "AB-CD" (`repeat_capitals`) and "Chapters V-X", and over a letter with a
 * full stop, which liblouis writes without one as if it were an initial (Rule II.12.b(1)): "F--J." and "x-y." "a", "i", and "o" are
 * no word signs, and liblouis may capitalize them alone.
 */
static int
ends_letter_sign(const widechar *cells, int at, int end) {
	spoken_part part = part_at(cells, at, end);
	int is_alone = only_trailing_marks(cells, part.first + 1, part.end);
	if (part.first == part.end) return 0;
	if (cells[at] == CELL_56) return 1;
	if (is_alone && part.first + 1 < part.end && cells[part.first + 1] == CELL_256) return 0;
	if (part.first > at) return cells[at - 2] == CELL_36;
	return is_upper_sign(cells[at]) && !(is_alone && (cells[at] == cells[at - 2] || is_one_of(cells[at], "aio")));
}

/*
 * Where the letters end that have a letter sign among their signs at `cells[at]`, apostrophes among them, "y'll", in the word that
 * begins at `cells[start]`, when only marks part them from a hyphen or a dash that ends its reach (`ends_letter_sign`); `at` for all
 * else, and for a letter that is the last one before its hyphen again, "su-u-ch" ⠎⠥⠤⠰⠥⠤⠡.
 */
static int
signed_letters_end(const widechar *cells, int start, int at, int end) {
	spoken_part part = part_at(cells, at, end);
	int stop = part.first;
	int next = part.end;
	int is_signed = 0;
	for (int k = at; k < part.first; k++) is_signed = is_signed || cells[k] == CELL_56;
	while (stop < part.end && (is_letter_cell(cells[stop]) || cells[stop] == CELL_3)) stop++;
	while (next < end && cells[next] == CELL_36) next++;
	if (!is_signed || stop == part.first || next == part.end || !only_trailing_marks(cells, stop, part.end)) return at;
	if (at > start + 1 && cells[at - 1] == CELL_36 && last_letter(cells[at - 2]) == cells[part.first]) return at;
	return ends_letter_sign(cells, next, end) ? stop : at;
}

/* Whether ⠤ at `cells[i]`, in the word that begins at `cells[start]`, is no hyphen or dash but the "com" that begins a word,
   "comments" ⠤⠰⠞⠎. */
static int
is_com(const widechar *cells, int start, int i) {
	return cells[i] == CELL_36 && (i == start || cells[i - 1] != CELL_36) && opens_word(cells, start, i);
}

/*
 * Writes the word `cells[start..end)` with the letters after a letter sign as TextMouth's own (`put_own_letters`) where a hyphen
 * or a dash and another word follow, since the sign's influence ends there (British 5.6.7; Rule II.12.a(4)):
 * liblouis took it on to the blank, and read "al-always" ⠰⠁⠇⠤⠁⠇⠺ as "al-alw" and "vitamin C--that" ⠰⠠⠉⠤⠤⠞ as "vitamin
 * C--t" (B338). After the letters of a word, or "com", ⠰ is no such sign, but begins "-tion" ⠰⠝ and its like.
 */
static void
end_letter_signs(const widechar *cells, int start, int end, int n, int has_letter_sign, cell_list *out) {
	static const widechar shortened_dash[] = {CELL_36, CELL_36, CELL_36};
	int still_signed = 0;
	(void)n;
	for (int i = start; i < end; i++) {
		/* Older exports shortened the double dash of "d——d" to three
		   cells. The third cannot be "com" beside a dash (EBAE XIII §44,
		   British 8.4.20). Restore the fourth before the letter sign. */
		if (has_letter_sign && cells[i] == CELL_56 && i + 1 < end && (is_letter_cell(cells[i + 1]) || cells[i + 1] == CELL_6) &&
				i >= start + 3 && (i == start + 3 || cells[i - 4] != CELL_36) && has_cells(cells, i - 3, i, shortened_dash, 3))
			put_cell(out, CELL_36);
		/* After an apostrophe ⠰ alone, "'n--n--not", or after ⠠⠠, "HA'AF--BUT": before one capital of TextMouth's own, "s'I", liblouis
		   would read "so'I". */
		int may_begin = has_letter_sign && (i == start || (is_leading_mark(cells[i - 1]) && !is_com(cells, start, i - 1)) ||
				/* A letter after an ampersand, "&c.--it" and "A&B--but"
				   (British 7.2.1, EBAE VIII §31d), has a sign of its own. */
				(cells[i] == CELL_56 && i >= start + 2 && cells[i - 2] == CELL_4 && cells[i - 1] == CELL_AND) ||
				(cells[i - 1] == CELL_3 && (cells[i] == CELL_56 || is_in_capitals(cells, i, end))));
		int stop = may_begin ? signed_letters_end(cells, start, i, end) : i;
		/* A letter sign can hold across a hyphen and a capital, as
		   in "V-X". End it at the dash in "X-Ray--but" with a blank
		   that place_own_cells takes back out (British 5.6.7). */
		if (i >= start + 2 && cells[i - 1] == CELL_36 && cells[i] != CELL_36) {
			int dash = cells[i - 2] == CELL_36;
			/* End it at a hyphen too for the ç of "ç-like", and
			   where ⠠⠄ before 's or 'd ends capitals in "CD's-it".
			   Spelled letters stay together, "ç-l-l", "CD's-H-H". */
			int accented = i - start == 4 && cells[start] == CELL_56 && cells[start + 1] == CELL_4 && is_letter_cell(cells[start + 2]);
			int suffix = i - start >= 5 && spells(cells, i - 5, i - 2, ",''") && is_one_of(cells[i - 2], "sd");
			int ends = dash || ((accented || suffix) && !is_spelled_word(cells, i - 2, end));
			/* Spelled beside a dash (EBAE XIII §39), "his" and "was"
			   take one cell from it in liblouis. The same gap keeps
			   both cells and lets the word have an italic sign. */
			int word = cells[i] == CELL_46 || cells[i] == ITALIC_BEGINS ? i + 1 : i;
			if ((still_signed && ends && (suffix || ends_letter_sign(cells, i, end))) ||
					(dash && (begins_with(cells, word, end, "his") || begins_with(cells, word, end, "was")))) {
				put_cell(out, CELL(OWN_DOTS));
				put_cell(out, CELL_BLANK);
				still_signed = 0;
			}
		}
		if (stop > i) {
			put_own_letters(cells, part_at(cells, i, end), stop, out);
			i = stop - 1;
		} else {
			if (may_begin && (cells[i] == CELL_56 || (is_in_capitals(cells, i, end) && cells[i + 2] == CELL_56))) still_signed = 1;
			/* put_capital_ending signs the T of "DON'T". Keep the
			   capital but stop the sign before "child" or "still". */
			if (i >= start + 2 && cells[i] == CELL_56 && cells[i - 1] == CELL_6 && cells[i - 2] == CELL_3) still_signed = 1;
			put_cell(out, cells[i]);
		}
	}
}

/* Whether `first` and `last`, two small letters, are those of a word with "dd" between them, whose sign ⠲ is the full
   stop too: "ODDS." and "O.S." are both ⠠⠠⠕⠲⠎⠲. */
static int
are_around_dd(char first, char last) {
	static const char *const words[] = {"adds", "addy", "eddy", "odds", "oddy"};
	for (size_t k = 0; k < sizeof words / sizeof words[0]; k++)
		if (first == words[k][0] && last == words[k][3]) return 1;
	return 0;
}

/*
 * Where the letters with full stops that begin at `cells[i]`, after ⠠⠠, end, "B.B.C."
 * ⠃⠲⠃⠲⠉⠲: two at least, and one more letter without a stop, "B.B.C". `i` for any
 * others, and for "ODDS." (`are_around_dd`).
 */
static int
dotted_letters_end(const widechar *cells, int i, int end) {
	int stop = i;
	while (stop + 1 < end && is_letter_cell(cells[stop]) && cells[stop + 1] == CELL_256) stop += 2;
	if (stop - i < 4) return i;
	if (stop - i == 4 && (stop == end || !is_letter_cell(cells[stop])) && are_around_dd(CELL_SIGNS[cells[i] - CELL_BLANK], CELL_SIGNS[cells[i + 2] - CELL_BLANK])) return i;
	if (stop < end && is_letter_cell(cells[stop]) && (stop + 1 == end || !is_upper_sign(cells[stop + 1]))) stop++;
	return stop;
}

/*
 * Writes the word `cells[start..end)` with a capital sign before each letter of
 * initials that have one ⠠⠠, "B.B.C." ⠠⠠⠃⠲⠃⠲⠉⠲: a "word" for that sign is "an
 * unbroken string consisting of only: letters, contractions, apostrophes, full
 * stops ..." (British 5.2.3), and liblouis read "B.b.c." (B219). A ⠠⠄ after them, which
 * has nothing more to end, is left out: it made "dd" of the last stop.
 */
static void
sign_dotted_letters(const widechar *cells, int start, int end, int n, int flag, cell_list *out) {
	(void)n;
	(void)flag;
	for (int i = start; i < end; i++) {
		int first = i + 2;
		int stop = first < end && cells[i] == CELL_6 && cells[i + 1] == CELL_6 ? dotted_letters_end(cells, first, end) : first;
		if (stop == first) {
			put_cell(out, cells[i]);
			continue;
		}
		for (int k = first; k < stop; k++) {
			if (is_letter_cell(cells[k])) put_cell(out, CELL_6);
			put_cell(out, cells[k]);
		}
		i = stop + 1 < end && cells[stop] == CELL_6 && cells[stop + 1] == CELL_3 ? stop + 1 : stop - 1;
	}
}

/*
 * Writes the word `cells[start..end)`, one with an ellipsis ⠄⠄⠄, with the marks on either side as
 * cells of TextMouth's own, for the ellipsis is "punctuated as a word" (Rule I.7) and liblouis takes
 * it for none: "..."" ⠄⠄⠄⠴⠄ was read as ". . ."'", "...?" as ". . .\"", "(...)" as "]''(", and "'..." ⠠⠦⠄⠄⠄ as
 * "His. . .". The brackets ⠠⠶ and ⠶⠄, and marks before letters, it reads right.
 */
static void
sign_ellipsis(const widechar *cells, int start, int end, int n, int flag, cell_list *out) {
	int at = start;
	int lead = start;
	int tail;
	(void)n;
	(void)flag;
	while (at < end && !(at + 2 < end && cells[at] == CELL_3 && cells[at + 1] == CELL_3 && cells[at + 2] == CELL_3)) at++;
	tail = at + 3;
	if (at == end || (at > start && cells[at - 1] == CELL_3) || (tail < end && cells[tail] == CELL_3)) {
		put_cells(out, cells, start, end);
		return;
	}
	while (lead < at && (cells[lead] == CELL_6 || cells[lead] == CELL_236 || cells[lead] == CELL_2356)) lead++;
	if (lead < at) {
		int k = lead;
		while (k < at && (is_upper_sign(cells[k]) || cells[k] == CELL_6 || cells[k] == CELL_3)) k++;
		/* Marks among the letters, as in program code, are read by the letters beside them. */
		if (k < at && !only_trailing_marks(cells, k, at)) tail = end + 1;
		lead = start;
	}
	if (tail > end) {
		put_cells(out, cells, start, end);
		return;
	}
	for (int k = start; k < lead; k++) {
		int is_after_6 = k > start && cells[k - 1] == CELL_6;
		if (cells[k] == CELL_6 && k + 1 < lead && cells[k + 1] == CELL_236) put_cell(out, CELL_6 | OWN_DOTS);
		else if (cells[k] == CELL_236 && !is_after_6) put_cell(out, CELL_35 | OWN_DOTS);
		else if (cells[k] == CELL_2356 && !is_after_6) put_cell(out, CELL_OF | OWN_DOTS);
		else if (cells[k] != CELL_236) put_cell(out, cells[k]);
	}
	put_cells(out, cells, lead, tail);
	if (!only_trailing_marks(cells, tail, end)) {
		put_cells(out, cells, tail, end);
		return;
	}
	for (int k = tail; k < end; k++) {
		int is_before_3 = k + 1 < end && cells[k + 1] == CELL_3;
		if (cells[k] == CELL_36 || cells[k] == ITALIC_ENDS || cells[k] == CELL_3) put_cell(out, cells[k]);
		else if (cells[k] == CELL_2356 && is_before_3) put_cells(out, cells, k, k + 1);
		else if (cells[k] == CELL_2356) put_cell(out, CELL_WITH | OWN_DOTS);
		else if (cells[k] == CELL_356 && is_before_3) put_cell(out, CELL_6 | OWN_DOTS);
		else put_cell(out, cells[k] | OWN_DOTS);
		if (cells[k] == CELL_356 && is_before_3) k++;
	}
}

/* Whether the sign at `cells[i]`, before `end`, is an asterisk ⠔⠔, EBAE's for every reference mark (Rule IV §21), or "[" ⠠⠶. */
static int
is_note_sign(const widechar *cells, int i, int end) {
	return i + 1 < end && ((cells[i] == CELL_35 && cells[i + 1] == CELL_35) ||
			(cells[i] == CELL_6 && cells[i + 1] == CELL_2356 && (i == 0 || cells[i - 1] != CELL_6)));
}

/* Whether nothing but closing marks stands from `cells[i]` to the end of its word at `end`, or to a dash, a slash, or a hyphen. One
   with a number after it may be the minus of "(-5)", and tells nothing. */
static int
closes_word(const widechar *cells, int i, int end) {
	for (; i < end; i++) {
		if (dash_or_slash(cells, i, end) || (cells[i] == CELL_36 && !is_number_at(cells, i + 1, end))) return 1;
		if (!is_closing_mark(cells[i])) return 0;
	}
	return 1;
}

/*
 * Whether a sign that no letter begins is at `cells[i]`, after the marks at the end of a word in `cells[start..end)`, a part of
 * the text that begins at `cells[0]`: an asterisk, "[", "(" ⠶, a number ⠼, or its dollar sign ⠲. "ea", "bb", "cc", "dd", "ff",
 * and "gg" stand only "between letters and/or contractions within a word" (EBAE XIII §42), so a lower sign before such a sign
 * is a mark: "home,*" ⠓⠕⠍⠑⠂⠔⠔, "end."[29]" ⠢⠙⠲⠴⠠⠶⠼⠃⠊⠶⠄. A note's sign may stand right after the letters too: "home**",
 * "home*1", and "that[29]", where ⠞ alone is the word.
 */
static int
is_sign_after_word(const widechar *cells, int start, int i, int end) {
	widechar before = cells[i - 1];
	int is_note = is_note_sign(cells, i, end);
	/* One before a dash or a hyphen closes, as the last of "(old 47(1)) -- old" and "((x))-old" (B147). */
	int is_bracket = cells[i] == CELL_2356 && !closes_word(cells, i + 1, end) && !is_note_sign(cells, i + 1, end);
	int is_number = is_number_at(cells, i, end);
	int is_dollar = cells[i] == CELL_256 && is_number_at(cells, i + 1, end);
	int after = i + 1;
	if (!(is_note || is_bracket || is_number || is_dollar) || opens_word(cells, start, i)) return 0;
	/* With no word before it ⠆ is "be" ("bebled" ⠆⠼⠙), and ⠄ and ⠲ belong to the number: "'5", "$5". */
	if (is_one_of(before, "12346'") && opens_word(cells, start, i - 1)) return 0;
	if (!is_trailing_mark(before)) {
		if (!is_note || cells[i] != CELL_35) return is_note && is_number_at(cells, i + 2, end);
		/* ⠔⠔ alone may be "inin", "feminine", and the first of the five cells of "within**" is the word's. */
		while (after < end && cells[after] == CELL_35) after++;
		return (after - i) % 2 == 0 && (before != CELL_35 || (i - 2 >= start && cells[i - 2] != CELL_35)) &&
				(after - i > 2 || is_number_at(cells, after, end));
	}
	/* ⠲ after "]" and the like is a full stop before a note's number. */
	if (is_dollar) return is_one_of(before, "12368");
	while (is_number && (is_digit_at(cells, after, end) || is_number_mark(cells, after, end))) after++;
	/* ⠼ is "ble" in "malleableize" ⠍⠁⠇⠇⠂⠼⠊⠵⠑. */
	if (is_number && after < end && is_letter_cell(cells[after])) return 0;
	/* A bracket before the sign has to close one, and opens one in "(that(53))". */
	if (before == CELL_2356)
		return is_pair_open(cells, i - 2, -1, i - 1, CELL_2356) && !(is_number && after < end && cells[after] == CELL_2356);
	if (is_bracket) return !is_pair_open(cells, i - 1, -1, i, CELL_2356);
	/* "§5" is ⠎⠄⠼⠑, and "p.5" and "ch.5" are a page and a chapter. */
	if (is_number && (before == CELL_3 || before == CELL_256)) {
		/* The ⠲ in "old[$5]" and "old($5)" belongs to the price. After
		   a closing bracket, as in "(old).5", it still ends the sentence. */
		if (before == CELL_256 && cells[i - 2] == CELL_2356 &&
				((i - 3 >= start && cells[i - 3] == CELL_6) || !is_pair_open(cells, i - 3, -1, i - 2, CELL_2356)))
			return 0;
		return is_trailing_mark(cells[i - 2]) || (before == CELL_256 && i - 3 >= start && is_upper_sign(cells[i - 3]));
	}
	return before != CELL_36;
}

/* Whether the ellipsis ⠄⠄⠄ begins at `cells[i]`, inside the word `cells[start..end)`, and parts two words, as British print has
   it, "said...that" ⠎⠙⠄⠄⠄⠞. One letter before it is a letter in "d...n", where others are left out, and in "E...eleven". */
static int
is_ellipsis_between(const widechar *cells, int start, int i, int end) {
	static const widechar ellipsis[] = {CELL_3, CELL_3, CELL_3};
	int after = i + 3;
	if (i <= start || !has_cells(cells, i, end, ellipsis, 3) || cells[i - 1] == CELL_3 || opens_word(cells, start, i) ||
			only_trailing_marks(cells, after, end) || cells[after] == CELL_3)
		return 0;
	if (!is_letter_cell(cells[i - 1]) || !opens_word(cells, start, i - 1)) return 1;
	if (cells[after] == CELL_6 && after + 1 < end) after++;
	return cells[after] != cells[i - 1] && !(is_letter_cell(cells[after]) && only_trailing_marks(cells, after + 1, end));
}

/* Writes the word `cells[start..end)` of contracted EBAE with each sign that ends a word (`is_sign_after_word`), and an
   ellipsis between two, as a word of its own, so that liblouis reads the marks and the word sign before it as at a blank. */
static void
part_signs(const widechar *cells, int start, int end, int n, int flag, cell_list *out) {
	(void)n;
	(void)flag;
	int after_ellipsis = -1;
	for (int i = start; i < end; i++) {
		int is_ellipsis = is_ellipsis_between(cells, start, i, end);
		/* A mark after the ellipsis is its own, and a bracket or ⠦ may open what follows. */
		if (is_ellipsis && (!is_trailing_mark(cells[i + 3]) || cells[i + 3] == CELL_236 || cells[i + 3] == CELL_2356)) after_ellipsis = i + 3;
		if (is_ellipsis || i == after_ellipsis || (i > start && is_sign_after_word(cells, start, i, end))) {
			put_cell(out, CELL_BLANK);
			put_cell(out, PARTS_WORDS);
			put_cell(out, CELL_BLANK);
			start = i;
		}
		put_cell(out, cells[i]);
	}
}

/* What `rewrite_words` writes a word with: `sign_dotted_letters`, `sign_ellipsis`, `repeat_capitals`, and `part_signs`, which have
   no use for its `flag`; `sign_numbers`, whose `flag` says whether the table is contracted; or
   `fix_ebae_word`, whose says whether it reads ⠰ (`has_letter_sign`). */
typedef void (*word_writer)(const widechar *cells, int start, int end, int n, int flag, cell_list *out);

/*
 * Rewrites `cells[0..n)` word by word with `write`: returns the new cells,
 * which the caller frees, and sets `*count` to how many there are. Words are
 * the cells between blanks. The most a word grows is five times (a lone
 * "still" sign and its period become seven cells from two), so `6 * n + 16`
 * cells is room for any input. Returns NULL when there is no memory.
 */
static widechar *
rewrite_words(const widechar *cells, int n, int flag, word_writer write, int *count) {
	int reads_dashes = write == fix_ebae_word || write == end_letter_signs;
	cell_list out = {malloc(((size_t)n * 6 + 16) * sizeof(widechar)), 0, NULL, 0};
	int i = 0;
	/* Whether the cells are in computer braille, between ⠸⠬ and ⠸⠱, where
	   no cell is a contraction or a number sign and nothing is rewritten. */
	int in_computer = 0;
	if (out.cells == NULL) return NULL;
	while (i < n) {
		int end = i;
		if (cells[i] == CELL_BLANK) {
			put_cell(&out, cells[i++]);
			continue;
		}
		/* Read the prose on its side of the dash, even if a quote
		   or bracket comes between it and the computer passage.
		   Keep the other punctuation with its address. */
		int after_code = 0, after_dash = 0;
		while (end < n && cells[end] != CELL_BLANK) {
			if (reads_dashes && end + 1 < n) {
				if (cells[end] == CELL_456) {
					if (cells[end + 1] == CELL_156) after_code = 1;
					if (cells[end + 1] == CELL_346 && after_dash) break;
				} else if (cells[end] == CELL_36 && cells[end + 1] == CELL_36) {
					if (after_code) break;
					after_dash = 1;
				}
			}
			end++;
		}
		/* Only sign_numbers can skip a whole address within this word
		   while still reading the marks on its two sides. */
		int inside = in_computer;
		if (touches_computer_braille(cells, i, end, &in_computer) &&
				(write != sign_numbers || inside || in_computer))
			put_cells(&out, cells, i, end);
		else
			write(cells, i, end, n, flag, &out);
		i = end;
	}
	*count = out.count;
	return out.cells;
}

/*
 * Rewrites what liblouis misreads in EBAE's cells `cells[0..n)`: the ellipses
 * (`sign_ellipsis`), the capitals (`repeat_capitals`), in contracted EBAE the
 * words before a note's sign (`part_signs`), and the numbers
 * (`sign_numbers`), when `signs` is set, and then, in contracted EBAE, the
 * stammered words (`spell_stammers`), `signs` again, all others (`fix_ebae_word`),
 * and how far a letter sign reaches (`end_letter_signs`). Returns the new cells, which the caller frees, and
 * sets `*count` to how many there are; or returns NULL and leaves `*count` alone,
 * for the caller to read the cells as they are, when there is nothing to rewrite
 * or no memory.
 */
static widechar *
fix_ebae_cells(const table_emphasis *emphasis, const widechar *cells, int n, int signs, int *count) {
	const struct {
		int is_used;
		int flag;
		word_writer write;
	} passes[] = {
			{signs, 0, sign_ellipsis},
			{signs, 0, repeat_capitals},
			{signs && emphasis->contracted, 0, part_signs},
			{signs, emphasis->contracted, sign_numbers},
			{signs && emphasis->contracted, emphasis->has_letter_sign, spell_stammers},
			{emphasis->contracted, emphasis->has_letter_sign, fix_ebae_word},
			/* After the pass that writes letter signs of its own, and
			   only where place_own_cells can remove the eight-dot gaps. */
			{signs && emphasis->contracted, emphasis->has_letter_sign, end_letter_signs},
	};
	widechar *words = NULL;
	for (size_t k = 0; k < sizeof passes / sizeof passes[0]; k++) {
		widechar *next = passes[k].is_used ? rewrite_words(words != NULL ? words : cells, n, passes[k].flag, passes[k].write, &n) : NULL;
		if (next == NULL) continue;
		free(words);
		words = next;
	}
	if (words != NULL) *count = n;
	return words;
}

/*
 * The EBAE pass's safety net (`read_ebae`): reads `cells[0..n)` by liblouis
 * alone, exactly as `back` read them before the pass, and when that
 * reading's text differs from `*result`'s, the pass's reading of the same
 * cells, in any character (case included), puts liblouis's reading in
 * `*result` in its place, without the pass's emphasis: only liblouis's own
 * bits in `from_liblouis` are kept. Returns 1, or 0 when the translation
 * fails, leaving `*result` empty.
 */
static int
keep_liblouis_words(const char *table, int quotes, const widechar *cells, int n, formtype from_liblouis,
		translation *result) {
	translation alone;
	if (!read_cells(table, quotes, cells, n, &alone)) {
		free_translation(result);
		return 0;
	}
	if (alone.length == result->length &&
			memcmp(alone.chars, result->chars, (size_t)alone.length * sizeof(widechar)) == 0) {
		free_translation(&alone);
		return 1;
	}
	for (int k = 0; k < alone.length; k++) alone.typeform[k] &= from_liblouis;
	free_translation(result);
	*result = alone;
	return 1;
}

/*
 * Reads `cells[0..n)` back to print into `*result` with a table that writes
 * its emphasis in EBAE's signs (`read_braille`), whose emphasis liblouis
 * 3.39.0 reads wrongly: it takes ⠨ before a letter a to j for a decimal
 * point (".cat"), ⠨⠅ for "=", ⠨⠍ for "µ", and ⠨⠂ for ">", and elsewhere
 * drops the sign with its emphasis, and lets a passage run to the end of the
 * paragraph. Its own EBAE writes a period before a word, "=", "µ", and ">"
 * with those cells, so the braille cannot tell them from a sign. The pass
 * (`strip_ebae_signs`) leaves out signs liblouis drops anyway (`may_strip`)
 * and the signs identified by context (`sure_signs`). Each character takes the emphasis of
 * the cell it was read from (`give_cells_emphasis`). liblouis is still given
 * a typeform array, as every reading is, so that a sign the pass leaves is
 * read as liblouis read it; the emphasis liblouis reports is replaced.
 *
 * Leaving a sign out can still change how liblouis reads the cells around
 * it, which no test of the sign and the cell after it alone shows
 * (verifier, October 24, 2026): with the sign gone, contracted EBAE reads
 * "(" ⠶ and "be" ⠆ together as "}", so "(before" came back "}from", and
 * uncontracted EBAE read "25 -- before" as "25–before" once the bold sign
 * after its dash was gone. So a record the pass left a cell out of is
 * also read by liblouis alone (`keep_liblouis_words`), and wherever the two
 * readings differ in any character, liblouis's is the record's: the words
 * are those liblouis reads with the certain signs removed. Returns 1, or 0
 * when a translation fails.
 */
static int
read_ebae(const char *table, const table_emphasis *emphasis, const widechar *cells, int n,
		translation *result) {
	widechar *kept = malloc(((size_t)n + 1) * sizeof *kept);
	formtype *bits = malloc(((size_t)n + 1) * sizeof *bits);
	/* The cells that are surely signs (`strip_ebae_signs`), which the
	   safety net's reading leaves out too. */
	unsigned char *sure_signs = calloc((size_t)n + 1, 1);
	formtype from_liblouis = 0;
	int count = n;
	int ok = 0;
	memset(result, 0, sizeof *result);
	/* liblouis's own reading of the classes the pass does not read. */
	for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++)
		if (emphasis->code[k] != CODE_EBAE) from_liblouis |= emphasis->bit[k];
	if (kept != NULL && bits != NULL && sure_signs != NULL) {
		count = strip_ebae_signs(emphasis, cells, n, kept, bits, sure_signs);
		ok = read_kept_cells(table, emphasis->has_letter_sign, kept, bits, count, from_liblouis, result);
	}
	/* With no cell left out, liblouis read the very cells it reads alone.
	   Otherwise it reads them again alone, without the cells that are
	   surely signs. */
	if (ok && count < n) {
		int alone = 0;
		for (int i = 0; i < n; i++)
			if (!sure_signs[i]) kept[alone++] = cells[i];
		ok = keep_liblouis_words(table, emphasis->has_letter_sign, kept, alone, from_liblouis, result);
	}
	free(kept);
	free(bits);
	free(sure_signs);
	return ok;
}

/* MARK: - Fixing UEB's known misreadings */

/*
 * What contracted UEB's table (liblouis's en-ueb-g2.ctb) misreads in books
 * (B202, December 21, 2026). In UEB a cell is a word, a letter, or a mark by
 * whether it is "standing alone": from a space, a hyphen, or a dash up to the next
 * one, with only opening signs before it and closing signs after it (Rules of
 * Unified English Braille, 2024, 2.6). liblouis looks at the cells right beside
 * it, and so read
 * - a letter after a mark or a bracket as its word: "e.g." as "e.go.", and in
 *   capitals "DON'T" as "DON'That";
 * - a word before a closing bracket as its letters, "(it)" as "(x)" and "(him)" as
 *   "(hm)", and "enough" ⠢ beside a dash as "en";
 * - ⠂ ⠆ ⠒ ⠖ before a closing bracket as "ea", "bb", "cc", and "ff", so that
 *   "(What a thing!)" ended in "thingff)", and before a slash: "httpcc//";
 * - a semicolon after a mark or a bracket as "be": "the country);";
 * - an opening quotation mark after a dash as a question mark;
 * - letters in capitals after ⠰ with only the first a capital: "CD" as "Cd";
 * - "ing" ⠬ with no letter before it as a private character, a hole in the text:
 *   "brown(ing)" (10.4.3).
 * So before liblouis reads the words, each part of a word between hyphens and
 * dashes is written as it reads them right (`fix_ueb_part`): a letter and a
 * semicolon after ⠰, the sign that tells them from a word in UEB too (5.7.1), the
 * lower wordsigns and that "ing" spelled out, and a gap before a bracket or a slash or
 * after a hyphen or dash: a blank, which is taken out of the print again (`drop_gaps`).
 */

/* Writes a gap (`drop_gaps`): a blank that stands for no cell. */
static void
put_gap(cell_list *out) {
	out->at = -1;
	put_cell(out, CELL_BLANK);
}

/* The length of UEB's round, square, or curly bracket at `cells[i]`, ⠐⠣ ⠨⠣ ⠸⠣, or
   of the one that opens a transcriber's note, ⠈⠨⠣; with `closes`, of their pairs, ⠐⠜
   ⠨⠜ ⠸⠜ ⠈⠨⠜. 0 for none. ⠈⠣ and ⠈⠜ are "<" and ">". */
static int
ueb_bracket_at(const widechar *cells, int i, int end, int closes) {
	int is_note = i + 2 < end && cells[i] == CELL_4 && cells[i + 1] == CELL_46;
	int k = i + is_note;
	if (k + 1 >= end || !(cells[k] == CELL_5 || cells[k] == CELL_46 || cells[k] == CELL_456)) return 0;
	return cells[k + 1] == (closes ? CELL_345 : CELL_126) ? is_note + 2 : 0;
}

/*
 * The length of the sign at `cells[i]`, before `cells[stop]`, that may stand
 * between a space and a word standing alone (2.6.2): a bracket, an opening
 * quotation mark ⠦ ⠠⠦ ⠘⠦ ⠸⠦ or ⠠⠶, an apostrophe, a capitals indicator, or a
 * typeform's prefix with ⠆, ⠂, or ⠶; 0 for none. ⠦ and ⠶ with nothing or a closing
 * bracket after them are "his" and "were". `*before` is set to CELL_126 by a bracket,
 * and to a mark's cell by a mark; an indicator leaves it.
 */
static int
ueb_opening_at(const widechar *cells, int i, int stop, widechar *before) {
	int bracket = ueb_bracket_at(cells, i, stop, 0);
	int mark = cells[i] == CELL_6 || cells[i] == CELL_45 || cells[i] == CELL_456 ? i + 1 : i;
	int has_more = mark + 1 < stop && ueb_bracket_at(cells, mark + 1, stop, 1) == 0;
	int is_quote = has_more && (cells[mark] == CELL_236 || (cells[mark] == CELL_2356 && cells[i] == CELL_6));
	if (bracket > 0) {
		*before = CELL_126;
		return bracket;
	}
	if (is_quote || (has_more && cells[i] == CELL_3)) {
		*before = cells[i] == CELL_3 ? CELL_3 : CELL_236;
		return mark + 1 - i;
	}
	if (cells[i] == CELL_6) return mark < stop && cells[mark] != CELL_3;
	for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++) {
		int last = i + EMPHASIS_CLASSES[k].ueb_length;
		if (has_cells(cells, i, stop, EMPHASIS_CLASSES[k].ueb, EMPHASIS_CLASSES[k].ueb_length) && last < stop &&
				(cells[last] == CELL_2 || cells[last] == CELL_23 || cells[last] == CELL_2356))
			return last + 1 - i;
	}
	return 0;
}

/* Whether "%" ⠨⠴, "+" ⠐⠖, or "×" ⠐⠦ is at `cells[i]`, before `end`, whose last cell is a mark for liblouis: "B+" read "But+". */
static int
is_sign_like_mark(const widechar *cells, int i, int end) {
	return i >= 0 && i + 1 < end && ((cells[i] == CELL_46 && cells[i + 1] == CELL_356) ||
			(cells[i] == CELL_5 && (cells[i + 1] == CELL_235 || cells[i + 1] == CELL_236)));
}

/*
 * The length of the sign that ends right before `cells[i]`, and begins at
 * `cells[first]` or later, that may stand between a word standing alone and a
 * space (2.6.3): a bracket, a mark ⠂ ⠆ ⠒ ⠲ ⠖ ⠦, a closing quotation mark ⠴ ⠠⠴ ⠘⠴
 * ⠸⠴ or ⠠⠶, an apostrophe, or the end of capitals ⠠⠄; 0 for none.
 */
static int
ueb_closing_before(const widechar *cells, int first, int i) {
	widechar mark = cells[i - 1];
	widechar prefix = i - 2 >= first ? cells[i - 2] : CELL_BLANK;
	if (i - 3 >= first && ueb_bracket_at(cells, i - 3, i, 1) == 3) return 3;
	/* ⠈⠸⠜ and ⠸⠸⠜ are "⊳" and "⊵". */
	if (mark == CELL_345 && prefix == CELL_456 && i - 3 >= first &&
			(cells[i - 3] == CELL_4 || cells[i - 3] == CELL_456))
		return 0;
	if (i - 2 >= first && ueb_bracket_at(cells, i - 2, i, 1) == 2) return 2;
	if (mark == CELL_2356) return prefix == CELL_6 ? 2 : 0;
	if (mark == CELL_36 || !is_trailing_mark(mark) || is_sign_like_mark(cells, i - 2, i)) return 0;
	if (mark == CELL_356 && (prefix == CELL_45 || prefix == CELL_456)) return 2;
	return (mark == CELL_356 || mark == CELL_3) && prefix == CELL_6 ? 2 : 1;
}

/* The cell after the number at `cells[i]`: ⠼, its digits, and the commas ⠂, points
   ⠲, spaces ⠐, and fraction lines ⠌ with a digit after them (6.2 and 6.3). "4..7"
   ⠼⠙⠲⠲⠛ is one number too. */
static int
skip_ueb_number(const widechar *cells, int i, int end) {
	for (i++; i < end; i++) {
		int digit = i;
		if (is_digit_cell(cells[i])) continue;
		while (digit < end && cells[digit] == CELL_256) digit++;
		if (cells[i] == CELL_2 || cells[i] == CELL_5 || cells[i] == CELL_34) digit++;
		if (digit == i || !is_digit_at(cells, digit, end)) break;
		i = digit;
	}
	return i;
}

/* The length of the quotation mark at `cells[i]`, before `cells[end]`: ⠦ or ⠴, alone or after ⠠, ⠘ or ⠸, or ⠠⠶; 0 for none. */
static int
ueb_quote_at(const widechar *cells, int i, int end) {
	int has_prefix = i < end && is_one_of(cells[i], ",^_");
	widechar mark = i + has_prefix < end ? cells[i + has_prefix] : CELL_BLANK;
	return mark == CELL_236 || mark == CELL_356 || (mark == CELL_2356 && has_prefix && cells[i] == CELL_6) ? has_prefix + 1 : 0;
}

/* Where the quotation marks at `cells[i]` end that belong to the mark before them, and the question marks: those that close,
   and ⠦ with no letter after it. */
static int
skip_closing_quotes(const widechar *cells, int i, int end) {
	int length;
	while ((length = ueb_quote_at(cells, i, end)) > 0) {
		int after = i + length;
		if (cells[after - 1] == CELL_236 && after < end && ueb_quote_at(cells, after, end) == 0 &&
				(is_letter_cell(cells[after]) || is_upper_sign(cells[after]) || cells[after] == CELL_6))
			break;
		i = after;
	}
	return i;
}

/* Whether a sign that is part of no word is at `cells[i]`, before `end`, where a contraction can't be either: a number ⠼, a
   mark but those that are "ea", "bb", "cc", "ff", and "gg" too, a bracket, or a sign of two cells (sections 3 and 7). */
static int
is_ueb_sign_at(const widechar *cells, int i, int end) {
	static const struct {
		widechar prefix;
		const char *next;
	} signs[] = {
			{CELL_5, "96-8/7"}, /* * + − × ÷ = */
			{CELL_4, "a&<>59slecyfn,"}, /* @ & < > ^ ~ $ £ € ¢ ¥ ₣ ₦ † ‡ */
			{CELL_45, "spcrtj"}, /* § ¶ © ® ™ ° */
			{CELL_46, "0-"}, /* % _ */
			{CELL_456, "/*?\\"}, /* / \ # | */
	};
	if (i >= end) return 0;
	if (is_one_of(cells[i], "#4-'") || ueb_quote_at(cells, i, end) > 0 || ueb_bracket_at(cells, i, end, 0) > 0 || ueb_bracket_at(cells, i, end, 1) > 0)
		return 1;
	for (size_t k = 0; k < sizeof signs / sizeof signs[0]; k++)
		if (cells[i] == signs[k].prefix && i + 1 < end && is_one_of(cells[i + 1], signs[k].next)) return 1;
	return 0;
}

/* Whether a closing bracket ⠜ or quotation mark ⠴ ends right before `cells[i]`, in the word from `cells[start]` on. liblouis
   reads ⠆ and ⠲ after one as "be" and "dis". */
static int
is_after_closing_sign(const widechar *cells, int start, int i) {
	return i > start && (cells[i - 1] == CELL_345 || cells[i - 1] == CELL_356);
}

/* Whether ⠂ ⠆ ⠒ or ⠖ at `cells[i]`, or ⠲ after a closing bracket or quotation mark, has a sign after it that no letter
   begins, and so is a mark: "ea", "bb", "cc", and "ff" stand between letters and contractions alone (10.6.5). "home,*" is
   ⠓⠕⠍⠑⠂⠐⠔, and "http://" ⠓⠞⠞⠏⠒⠸⠌⠸⠌. The word begins at `cells[start]`. */
static int
is_mark_before_sign(const widechar *cells, int start, int i, int end) {
	/* A run of letters can occupy the whole word, leaving no cell for a
	   mark or for the sign that would have to follow it. */
	if (i + 1 >= end) return 0;
	return (is_one_of(cells[i], "1236") || (cells[i] == CELL_256 && is_after_closing_sign(cells, start, i))) && is_ueb_sign_at(cells, i + 1, end);
}

/* The end of the letters at `cells[i]`, capital signs before them aside; 0 when there are
   none, or when a contraction goes on from them, "first" ⠋⠌. */
static int
ueb_letters_end(const widechar *cells, int i, int end) {
	int stop;
	while (i < end && cells[i] == CELL_6) i++;
	stop = i;
	while (stop < end && is_letter_cell(cells[stop])) stop++;
	if (stop < end && (is_upper_sign(cells[stop]) || cells[stop] == CELL_26 || cells[stop] == CELL_35)) return 0;
	return stop > i ? stop : 0;
}

/* Whether an apostrophe is at `cells[i]`, and not the second cell of the end of
   capitals ⠠⠄, "BBCNews" ⠠⠠⠃⠃⠉⠠⠄⠠⠝⠑⠺⠎. */
static int
is_ueb_apostrophe(const widechar *cells, int i) {
	return cells[i] == CELL_3 && (i == 0 || cells[i - 1] != CELL_6);
}

/* Whether an apostrophe with a capital sign after it is at `cells[i]`, inside a word
   in capitals: "DON'T" ⠠⠠⠙⠕⠝⠄⠠⠞, or a name, "O'Sullivan". */
static int
is_apostrophe_before_capital(const widechar *cells, int i, int end) {
	return i + 2 < end && is_ueb_apostrophe(cells, i) && cells[i + 1] == CELL_6;
}

/* Whether an apostrophe and one of the endings 's, 't, 'd, and 'm are at `cells[i]`. */
static int
is_ending_at(const widechar *cells, int i, int end) {
	return i + 1 < end && is_ueb_apostrophe(cells, i) && is_one_of(cells[i + 1], "stdm");
}

/* Whether the apostrophe at `cells[i]`, inside a word, has one letter after it, up to
   the word's end or a second apostrophe, that liblouis reads as its word: "li'l" as
   "li'like". It reads the endings right (`is_ending_at`) but before an apostrophe. */
static int
is_apostrophe_before_letter(const widechar *cells, int i, int end) {
	return i + 1 < end && is_ueb_apostrophe(cells, i) && is_letter_cell(cells[i + 1]) && !is_ending_at(cells, i, end) &&
			(i + 2 == end || cells[i + 2] == CELL_3);
}

/*
 * Whether ⠤ at `cells[i]`, in the word that begins at `cells[start]`, is a hyphen or
 * ends a dash, beside which a word stands alone (2.6.1), and no second cell of "−"
 * ⠐⠤, "_" ⠨⠤, or the macron ⠈⠤ of the letter after it, "cāke" ⠉⠈⠤⠁⠅⠑.
 */
static int
is_ueb_hyphen(const widechar *cells, int start, int i) {
	widechar before = i > start ? cells[i - 1] : CELL_BLANK;
	return cells[i] == CELL_36 && before != CELL_5 && before != CELL_46 && before != CELL_4;
}

/* Whether the cell `cells[i]` follows no letter: it is the first of its part of the
   word, `cells[core]`, or comes after an apostrophe, a capital sign, or a slash ⠸⠌. */
static int
follows_no_letter(const widechar *cells, int core, int i) {
	return i == core || cells[i - 1] == CELL_3 || cells[i - 1] == CELL_6 ||
			(i - 2 >= core && cells[i - 1] == CELL_34 && cells[i - 2] == CELL_456);
}

/*
 * Writes the cells of a word in capitals from `cells[core]`, after ⠠⠠, up to an
 * apostrophe with a capital sign after it, in the letters that liblouis reads them as
 * where they stand alone: ⠠⠠⠭⠄⠠⠎ is "IT'S", but beside the second sign ⠭ would
 * be "X". Returns the cell to go on with, `core` when it wrote nothing.
 */
static int
put_capitals_before_apostrophe(const char *table, const widechar *cells, int core, int closing, cell_list *out) {
	int stop = core;
	int is_word;
	translation print;
	while (stop < closing && cells[stop] != CELL_3) stop++;
	if (stop == core || !is_apostrophe_before_capital(cells, stop, closing)) return core;
	if (!translate(table, 0, cells + core, NULL, stop - core, 0, &print)) return core;
	/* `rewrite_ueb` has room for six cells in place of each. */
	is_word = print.length > 0 && print.length <= 6 * (stop - core + 1);
	for (int k = 0; k < print.length; k++) is_word &= print.chars[k] >= 'a' && print.chars[k] <= 'z';
	out->at = core;
	for (int k = 0; is_word && k < print.length; k++) put_cell(out, letter_cell((char)print.chars[k]));
	free_translation(&print);
	return is_word ? stop : core;
}

/*
 * The letters of the sign at `cells[i]` that liblouis reads wrongly where no letter is before it: "ing", and
 * a sign for two letters before a letter with a macron ⠈⠤ or a breve ⠈⠬, where it reads the sign's
 * word, "Shallāh" for "Shāh" ⠠⠩⠈⠤⠁⠓. NULL for any other.
 */
static const char *
ueb_sign_in_letters(const widechar *cells, int i, int end) {
	if (cells[i] == CELL_346) return "ing";
	if (i + 2 >= end || cells[i + 1] != CELL_4 || !(cells[i + 2] == CELL_36 || cells[i + 2] == CELL_346)) return NULL;
	return digraph_letters(cells[i]);
}

/*
 * Writes the letters of a word's part, `cells[core..closing)`, with ⠰ before those
 * that liblouis would read as a word though they don't stand alone: letters after
 * a mark or a bracket (`ueb_letters_end`), "e.g." and "word(s)", and after an
 * apostrophe, "DON'T" and "li'l". ⠰ goes after the capital signs, where liblouis
 * reads all the letters as capitals. ⠂ ⠆ ⠒ ⠖ and ⠄ after a letter are "ea", "bb",
 * "cc", "ff", and a part of the word, "it's"; they are marks after ⠰, a number, or
 * another mark. "ing" is spelled out where no letter is before it, and a gap goes
 * between two endings, "didn't've", which read "didn'that've". Returns whether a gap
 * may follow: the last letters stand alone, or have their ⠰.
 */
static int
put_ueb_letters(const char *table, const widechar *cells, int part, int core, int closing, cell_list *out) {
	int after_mark = 0;
	int after_number = 0;
	/* After ⠼ nothing is contracted up to a space, a hyphen, or a dash (6.5). */
	int has_number = 0;
	int may_have_gap = cells[core] != CELL_3456;
	int is_capitals = core - 2 >= part && cells[core - 1] == CELL_6 && cells[core - 2] == CELL_6;
	/* The letters before "−", "_", "+", "%", a macron, and a gap stand alone for liblouis: "y−x". */
	int first_end = ueb_letters_end(cells, core, closing);
	int is_beside_sign = first_end > 0 && ((first_end + 1 < closing && cells[first_end + 1] == CELL_36) ||
			is_sign_like_mark(cells, first_end, closing) || is_mark_before_sign(cells, core, first_end, closing));
	int i = is_capitals ? put_capitals_before_apostrophe(table, cells, core, closing, out) : core;
	const char *word;
	while (i < closing) {
		int bracket = ueb_bracket_at(cells, i, closing, 0) + ueb_bracket_at(cells, i, closing, 1);
		int stop = i + 1;
		int needs_sign = after_mark || (i == core && is_beside_sign);
		int letters = needs_sign && bracket == 0 ? ueb_letters_end(cells, i, closing) : 0;
		int is_mark = 0;
		if (bracket > 0) {
			stop = i + bracket;
			is_mark = 1;
		} else if (cells[i] == CELL_3456) {
			stop = skip_ueb_number(cells, i, closing);
			has_number = 1;
		} else if (letters > 0) {
			int first = i;
			while (cells[first] == CELL_6) first++;
			put_cells(out, cells, i, first);
			out->at = first;
			put_cell(out, CELL_56);
			i = first;
			stop = letters;
			may_have_gap = 1;
		} else if (cells[i] == CELL_56 && i + 3 < closing && cells[i + 1] == CELL_6 && cells[i + 2] == CELL_6 &&
				is_letter_cell(cells[i + 3])) {
			/* "CD" ⠰⠠⠠⠉⠙. */
			put_cells(out, cells, i + 1, i + 3);
			put_cells(out, cells, i, i + 1);
			i += 3;
			continue;
		} else if (!has_number && (word = ueb_sign_in_letters(cells, i, closing)) != NULL &&
				((cells[i] == CELL_346 && after_mark) || follows_no_letter(cells, core, i))) {
			out->at = i;
			put_letters(out, word);
			after_mark = after_number = 0;
			i = stop;
			continue;
		} else if (is_mark_before_sign(cells, core, i, closing)) {
			out->at = i;
			if (cells[i] == CELL_23 && is_after_closing_sign(cells, core, i)) put_cell(out, CELL_56);
			/* A quotation mark that closes after it would be "was" after a gap. */
			stop = skip_closing_quotes(cells, stop, closing);
			put_cells(out, cells, i, stop);
			put_gap(out);
			after_mark = 1;
			after_number = 0;
			i = stop;
			continue;
		} else if (cells[i] == CELL_256 || cells[i] == CELL_236 || cells[i] == CELL_356) {
			/* ⠲ at the start of the letters is "dis". */
			is_mark = i > core;
		} else if (cells[i] == CELL_2356) {
			is_mark = i > part && cells[i - 1] == CELL_6;
		} else if (cells[i] == CELL_36) {
			/* "−" or "_", or the macron (`is_ueb_hyphen`), which stays beside its letter. */
			is_mark = cells[i - 1] != CELL_4;
		} else if (cells[i] == CELL_6) {
			is_mark = after_mark;
		} else if (!is_capitals && cells[i] == CELL_3 && i - 2 >= core && is_ending_at(cells, i - 2, i)) {
			put_gap(out);
		} else if (is_trailing_mark(cells[i])) {
			/* ⠒ after a capital sign is the "con" of "O'Connor". */
			is_mark = (after_mark && cells[i - 1] != CELL_6) || after_number || (i > core && cells[i - 1] == CELL_56) ||
					is_apostrophe_before_capital(cells, i, closing) || is_apostrophe_before_letter(cells, i, closing);
		} else if (after_mark) {
			may_have_gap = 0;
		}
		put_cells(out, cells, i, stop);
		after_number = cells[i] == CELL_3456;
		after_mark = is_mark;
		i = stop;
	}
	return may_have_gap;
}

/*
 * The word that the lower sign at `cells[core]` is where liblouis would read a mark
 * or a part of a word there: ⠢, "enough", beside any other sign (10.5.2), and ⠴,
 * "was", ⠦, "his", and ⠶, "were", beside a bracket and no mark (10.5.1): "(not his)
 * house". ⠠⠶ is "Were" alone too, which liblouis takes for the mark ("), and the
 * mark in brackets: "an inch by a double quote (")". NULL for none. The part of the
 * word ends at `stop`, and with `is_last` the word does; its closing signs begin at
 * `closing`, and `before` is the sign before the letters (`ueb_opening_at`).
 */
static const char *
lower_ueb_word(const widechar *cells, int core, int closing, int stop, int is_last, widechar before) {
	int ends_word = core + 1 == stop && is_last;
	int is_capital_were = core > 0 && core < stop && cells[core - 1] == CELL_6 && cells[core] == CELL_2356;
	if (core >= stop || (ends_word && before == CELL_BLANK && !is_capital_were)) return NULL;
	if (cells[core] == CELL_26) return closing == core + 1 ? "enough" : NULL;
	if (!(before == CELL_BLANK || before == CELL_126)) return NULL;
	if (!ends_word && ueb_bracket_at(cells, core + 1, stop, 1) == 0) return NULL;
	if (cells[core] == CELL_2356) return ends_word || !is_capital_were ? "were" : NULL;
	return cells[core] == CELL_356 ? "was" : cells[core] == CELL_236 ? "his" : NULL;
}

/*
 * Writes `cells[part..stop)`, a word's part up to a hyphen, a dash, or the word's end,
 * as liblouis reads it right with `table` (the comment above). `is_first` says that
 * the word begins with it, and `is_last` that it ends with it. `has_sign` says that ⠰
 * was written in the parts before, which reaches up to a blank for liblouis: "a.m.--it".
 */
static void
fix_ueb_part(const char *table, const widechar *cells, int part, int stop, int is_first, int is_last, int has_sign,
		cell_list *out) {
	widechar before = is_first ? CELL_BLANK : CELL_36;
	int has_quote = 0;
	int may_have_gap = 1;
	int has_gap = 0;
	int core = part;
	int closing = stop;
	int length;
	const char *word;
	while (core < stop && (length = ueb_opening_at(cells, core, stop, &before)) > 0) {
		has_quote |= before == CELL_236;
		core += length;
	}
	while (closing > core && (length = ueb_closing_before(cells, core, closing)) > 0) closing -= length;
	word = lower_ueb_word(cells, core, closing, stop, is_last, before);
	if ((has_quote || has_sign) && !is_first && closing > core) put_gap(out);
	put_cells(out, cells, part, core);
	if (word != NULL) {
		out->at = core;
		put_letters(out, word);
		closing = core + 1;
	} else if (closing > core) {
		may_have_gap = put_ueb_letters(table, cells, part, core, closing, out);
	}
	for (int i = closing; i < stop; i += length) {
		int bracket = ueb_bracket_at(cells, i, stop, 1);
		widechar mark = i > core ? cells[i - 1] : CELL_BLANK;
		/* "ea", "bb", "cc", "ff", and between two brackets "dis" (10.5 to 10.6). */
		int is_misread = mark == CELL_2 || mark == CELL_23 || mark == CELL_25 || mark == CELL_235 ||
				(mark == CELL_256 && is_after_closing_sign(cells, core, i - 1));
		/* Transcribers write no ⠰ before a letter between a hyphen and the end of
		   their note, "ge-r" (BANA's Braille Formats): it stays a letter. */
		int is_part_of_word = bracket == 3 && !is_first;
		length = bracket > 0 ? bracket : 1;
		if (bracket > 0 && (is_misread || (closing > core && may_have_gap && mark != CELL_345 && !is_part_of_word))) {
			put_gap(out);
			has_gap = 1;
		}
		out->at = i;
		/* "be" is never beside a hyphen or a dash (10.5.1), and after a gap ⠦ would
		   open a quotation. */
		if (cells[i] == CELL_23 ? i > closing || (closing == core && before == CELL_36) : cells[i] == CELL_236 && has_gap)
			put_cell(out, CELL_56);
		put_cells(out, cells, i, i + length);
	}
}

/* A bracket alone in quotation marks (`find_quoted_ueb_bracket`): the cells of the mark before it begin at `opening`, its
   own at `bracket`, those of the mark after it at `closing`, and what follows at `rest`. */
typedef struct {
	int opening;
	int bracket;
	int closing;
	int rest;
	/* Whether the bracket is one that closes, and how many open before the mark before it, less those that close after the
	   other mark. */
	int closes;
	int around;
} quoted_bracket;

/*
 * Whether the word `cells[start..end)` may be a bracket alone in quotation marks, with or
 * without brackets around them and marks after them: `type "(" first`, `(")").` Puts where it
 * is in `*quoted`. The lower sign beside such a bracket is the other quotation mark, and not the
 * "was", "his", or "were" of the same cells, as it is in `"(his)"` and `(his)?`. liblouis writes
 * the mark after an opening bracket as an opening one, ⠦, that before a closing one after a
 * blank as a closing one, ⠴, and typed marks as ⠠⠶ here and there. `is ")"` and `(it was)"`
 * have the same cells then, ⠴⠐⠜⠴: the paragraph tells (`bracket_balance`).
 */
static int
find_quoted_ueb_bracket(const widechar *cells, int start, int end, quoted_bracket *quoted) {
	int i = start;
	int length;
	quoted->around = 0;
	for (; (length = ueb_bracket_at(cells, i, end, 0)) > 0; i += length) quoted->around++;
	quoted->opening = i;
	quoted->bracket = i += ueb_quote_at(cells, i, end);
	if (i == quoted->opening) return 0;
	quoted->closes = ueb_bracket_at(cells, i, end, 1) > 0;
	while ((length = ueb_bracket_at(cells, i, end, quoted->closes)) > 0) i += length;
	quoted->closing = i;
	quoted->rest = i += ueb_quote_at(cells, i, end);
	if (quoted->closing == quoted->bracket || quoted->rest == quoted->closing) return 0;
	/* ⠦ after a closing bracket is a question mark. */
	if (quoted->closes && cells[i - 1] == CELL_236) return 0;
	for (; i < end; i += length) {
		length = ueb_bracket_at(cells, i, end, 1);
		quoted->around -= length > 0;
		if (length > 0) continue;
		length = 1 + (cells[i] == CELL_56 && i + 1 < end);
		if (!is_trailing_mark(cells[i + length - 1])) return 0;
	}
	return 1;
}

/* Writes the word `cells[start..end)`, a bracket in quotation marks, to `out`: ⠦ before the bracket and ⠴ after it, which
   liblouis reads as such, but two of ⠠⠦, ⠠⠴, and ⠠⠶ as they are, a semicolon with ⠰, not as "be", and a gap after a
   mark before a bracket, where a full stop is no "dis". */
static void
put_quoted_ueb_bracket(const widechar *cells, int start, int end, const quoted_bracket *quoted, cell_list *out) {
	int is_plain = quoted->bracket == quoted->opening + 1 || quoted->rest == quoted->closing + 1;
	put_cells(out, cells, start, quoted->opening);
	out->at = quoted->opening;
	if (is_plain) put_cell(out, CELL_236);
	else put_cells(out, cells, quoted->opening, quoted->bracket);
	put_cells(out, cells, quoted->bracket, quoted->closing);
	out->at = quoted->closing;
	if (is_plain) put_cell(out, CELL_356);
	else put_cells(out, cells, quoted->closing, quoted->rest);
	for (int i = quoted->rest; i < end; i++) {
		if (i > quoted->rest && ueb_bracket_at(cells, i, end, 1) > 0 && is_trailing_mark(cells[i - 1])) put_gap(out);
		out->at = i;
		if (cells[i] == CELL_23 && cells[i - 1] != CELL_56) put_cell(out, CELL_56);
		put_cell(out, cells[i]);
	}
}

/* How many brackets after a word close one before its end: `all`, and without those of labels, "a)" and "1)" (`is_ueb_label`),
   which may close none. */
typedef struct {
	int all;
	int sure;
} closing_brackets;

/*
 * Whether the word `cells[start..end)` is a bracket in quotation marks, which it puts in `*quoted`, and no
 * word beside brackets, with `open` brackets open before it and `left` that close one of those after it:
 * in `"(not his)"` one is open that nothing after it closes, `"(was)"` would close one that isn't open, and
 * after `"(was so)"` one closes that isn't.
 */
static int
is_quoted_ueb_bracket(const widechar *cells, int start, int end, int open, closing_brackets left, quoted_bracket *quoted) {
	if (!find_quoted_ueb_bracket(cells, start, end, quoted)) return 0;
	open += quoted->around;
	return quoted->closes ? open <= left.all : open >= left.sure;
}

/* Whether the word `cells[start..end)` is a number or a letter with its sign and a closing bracket, ⠼⠁⠐⠜ or ⠰⠁⠐⠜. */
static int
is_ueb_label(const widechar *cells, int start, int end) {
	int is_letter = cells[start] == CELL_56;
	int i = start + 1;
	if (!is_letter && cells[start] != CELL_3456) return 0;
	while (i < end && is_letter_cell(cells[i]) && !(is_letter && i > start + 1)) i++;
	return ueb_bracket_at(cells, i, end, 1) == end - i;
}

/* Takes the brackets that close (`closes`) and open in `cells[start..end)` into `*count` of those without their other one,
   from the first to the last, or from the last to the first to count those that close. */
static void
count_ueb_brackets(const widechar *cells, int start, int end, int closes, int *count) {
	int step = closes ? -1 : 1;
	for (int i = closes ? end - 1 : start; i >= start && i < end; i += step) {
		if (cells[i] != CELL_345 && cells[i] != CELL_126) continue;
		if (i == start || ueb_bracket_at(cells, i - 1, end, cells[i] == CELL_345) != 2) continue;
		if ((cells[i] == CELL_345) == closes) ++*count;
		else if (*count > 0) --*count;
	}
}

/*
 * Puts at the first cell of each word of `cells[0..count)` how many brackets after the word close one before
 * its end, in `left`. What may be a bracket in quotation marks is none that closes (`is_quoted_ueb_bracket`).
 */
static void
count_left_brackets(const widechar *cells, int count, closing_brackets *left) {
	quoted_bracket quoted;
	closing_brackets closing = {0, 0};
	for (int end = count, start; end > 0; end = start - 1) {
		for (start = end; start > 0 && cells[start - 1] != CELL_BLANK; start--) {}
		if (start == end) continue;
		left[start] = closing;
		if (find_quoted_ueb_bracket(cells, start, end, &quoted)) {
			closing.all = closing.all > quoted.around ? closing.all - quoted.around : 0;
			closing.sure = closing.sure > quoted.around ? closing.sure - quoted.around : 0;
		} else {
			count_ueb_brackets(cells, start, end, 1, &closing.all);
			if (!is_ueb_label(cells, start, end)) count_ueb_brackets(cells, start, end, 1, &closing.sure);
		}
	}
}

/* The end of the part that begins at `cells[part]` in the word `cells[start..end)`: the word's, or before a hyphen ⠤, a
   dash ⠠⠤, or a long dash ⠐⠠⠤, beside which a word stands alone too (2.6.1). Puts the place of its ⠤ in `*hyphen`. */
static int
ueb_part_end(const widechar *cells, int start, int part, int end, int *hyphen) {
	int stop = part;
	while (stop < end && !is_ueb_hyphen(cells, start, stop)) stop++;
	*hyphen = stop;
	if (stop < end && stop > part && cells[stop - 1] == CELL_6) stop--;
	if (stop < *hyphen && stop > part && cells[stop - 1] == CELL_5) stop--;
	return stop;
}

/* Writes the word `cells[start..end)` of uncontracted English UEB as it is, but with a gap after a hyphen or a dash with a
   quotation mark and a word after it, which begins there (7.6.7): liblouis read "said—“But I" as "said—?But I". Other
   languages with UEB's marks can have a letter in ⠦, or a contraction, as Filipino has in ⠤⠦. */
static void
put_uncontracted_ueb_word(const widechar *cells, int start, int end, cell_list *out) {
	for (int part = start, hyphen; part < end; part = hyphen + 1) {
		int stop = ueb_part_end(cells, start, part, end, &hyphen);
		int core = part;
		int has_quote = 0;
		int length;
		widechar before = CELL_36;
		for (; core < stop && (length = ueb_opening_at(cells, core, stop, &before)) > 0; core += length) has_quote |= before == CELL_236;
		while (stop > core && (length = ueb_closing_before(cells, core, stop)) > 0) stop -= length;
		if (has_quote && part > start && stop > core) put_gap(out);
		put_cells(out, cells, part, hyphen < end ? hyphen + 1 : end);
	}
}

/* Writes the word `cells[start..end)` part by part (`fix_ueb_part`, `ueb_part_end`). `*open` brackets are open
   before it, which this changes, and `left` close after it (`is_quoted_ueb_bracket`). */
static void
fix_ueb_word(const char *table, const widechar *cells, int start, int end, int *open, closing_brackets left, cell_list *out) {
	quoted_bracket quoted;
	int hyphen;
	int has_sign = 0;
	/* ⠬ alone is no "ing", which begins no word (10.4.3), but the visible space (6.2). */
	for (hyphen = start; hyphen < end && cells[hyphen] == CELL_346;) hyphen++;
	if (hyphen == end) {
		put_cells(out, cells, start, end);
		return;
	}
	if (is_quoted_ueb_bracket(cells, start, end, *open, left, &quoted)) {
		*open = *open > -quoted.around ? *open + quoted.around : 0;
		put_quoted_ueb_bracket(cells, start, end, &quoted, out);
		return;
	}
	count_ueb_brackets(cells, start, end, 0, open);
	for (int part = start; part < end; part = hyphen + 1) {
		int written = out->count;
		int stop = ueb_part_end(cells, start, part, end, &hyphen);
		fix_ueb_part(table, cells, part, stop, part == start, hyphen == end, has_sign, out);
		put_cells(out, cells, stop, hyphen < end ? hyphen + 1 : end);
		for (; written < out->count; written++) has_sign |= out->cells[written] == CELL_56;
	}
}

/* Whether the word `cells[start..end)` is in grade 1 mode, ⠰⠰, where nothing is contracted (5.3). */
static int
is_ueb_grade_1(const widechar *cells, int start, int end) {
	for (int k = start; k + 1 < end; k++)
		if (cells[k] == CELL_56 && cells[k + 1] == CELL_56) return 1;
	return 0;
}

/* MARK: - UEB's signs that liblouis doesn't read */

/*
 * The length of the UEB terminator at `cells[i..n)` of a class the table
 * writes in UEB, its prefix and ⠄ (⠨⠄ for italic), when it ends the cells
 * before it: the cell before it is not blank. 0 for none.
 */
static int
ueb_terminator_at(const table_emphasis *emphasis, const widechar *cells, int i, int n) {
	int found = 0;
	if (i == 0 || cells[i - 1] == CELL_BLANK) return 0;
	for (size_t k = 0; k < EMPHASIS_CLASS_COUNT; k++) {
		int length = EMPHASIS_CLASSES[k].ueb_length;
		if (emphasis->code[k] == CODE_UEB && has_cells(cells, i, n, EMPHASIS_CLASSES[k].ueb, length) &&
				i + length < n && cells[i + length] == CELL_3 && length + 1 > found)
			found = length + 1;
	}
	return found;
}

/*
 * What the signs of UEB say of the print of a cell, where liblouis reads the words around them
 * right, but not them (FU99): "The Bbc africa news", "H-o Can-have-i", "1945.in3", "Hen2O",
 * "fa\45/!erie". `take_ueb_sign` notes it by cell, and `settle_ueb_print` does as it says.
 */
#define PRINT_NOTHING 1  /* it is a sign, no letter or mark */
#define PRINT_QUOTE 2    /* a double quotation mark of two cells */
#define PRINT_RAISED 4   /* a digit or a sign of a superscript */
#define PRINT_LOWERED 8  /* a digit or a sign of a subscript */
#define PRINT_JOINED 16  /* a letter joined to the one before it */
#define PRINT_CAPITAL 32 /* a letter of a passage in capitals */
#define PRINT_MARK 64    /* a combining mark on the preceding letter */
#define PRINT_PAIR 128   /* the mark spans this letter and the next */

/* What holds at a cell of UEB until a sign, a space, or a hyphen ends it. */
typedef struct {
	/* A passage in capitals, ⠠⠠⠠ to ⠠⠄ (8.5). */
	int capitals;
	/* Grade 1, for a word, ⠰⠰, or a passage, ⠰⠰⠰ to ⠰⠄ (5.3 to 5.5). */
	enum { GRADE_2 = 0, GRADE_1_WORD, GRADE_1_PASSAGE } grade;
	/* A number, whose sign ⠼ also sets grade 1, up to a space, a hyphen, or a dash (6.5.1). */
	int number;
	/* A passage of numbers without their signs, ⠼⠼ to ⠼⠄ (6.9). */
	int numbers;
} ueb_modes;

/* The length of the join ⠘⠖ between letters, including the second letter's
   capital sign if present (§4.3.3, Æ is ⠠⠁⠠⠘⠖⠑). Zero for no join. */
static int
ueb_ligature_length(const widechar *cells, int i, int n) {
	int sign = i + (cells[i] == CELL_6);
	return i > 0 && sign + 2 < n && cells[sign] == CELL_45 && cells[sign + 1] == CELL_235 &&
			is_upper_sign(cells[i - 1]) && cells[sign + 2] != CELL_BLANK ? sign + 2 - i : 0;
}

static widechar joined_letter(widechar first, widechar second);

/* The standard modifiers in Rules of UEB (2024), §4.2, as Unicode combining
   marks. Only four have a form that spans a pair of letters. */
static widechar
ueb_modifier(const widechar *cells, int i, int pair) {
	static const struct {
		char sign[3];
		widechar single, double_mark;
	} marks[] = {
			{"@*", 0x338, 0}, {"@3", 0x336, 0}, {"@+", 0x306, 0x35D}, {"@-", 0x304, 0x35E},
			{"^&", 0x327, 0}, {"^*", 0x300, 0}, {"^%", 0x302, 0x1DCD}, {"^$", 0x30A, 0},
			{"^]", 0x303, 0x360}, {"^3", 0x308, 0}, {"^/", 0x301, 0}, {"^+", 0x30C, 0},
	};
	for (size_t k = 0; k < sizeof marks / sizeof marks[0]; k++)
		if (spells(cells, i, i + 2, marks[k].sign)) return pair ? marks[k].double_mark : marks[k].single;
	return 0;
}

/*
 * A modifier followed by ⠣ letters ⠜ applies to them all (4.2.5), or to
 * the one letter a ligature makes of them (4.3.4). These letters cannot
 * be contracted (4.2.4). Give the mark one place in the reading, just
 * after the first letter or the ligature. A letter holds that place so
 * capitals continue across it (4.2.3). The grouping signs themselves
 * would read as "gh" and "ar" and end capitals in grade 1.
 */
static int
put_ueb_modified_group(const widechar *cells, int i, int n, int number, unsigned char *prints, cell_list *bare) {
	int first = i + 3;
	if (i + 5 >= n || !is_letter_cell(cells[first]) || !ueb_modifier(cells, i, 0)) return 0;
	int join = ueb_ligature_length(cells, first + 1, n);
	int second = first + 1 + join;
	int end = second;
	while (end < n && is_letter_cell(cells[end])) end++;
	if (end == second || end >= n || cells[end] != CELL_345 || (join && end != second + 1)) return 0;
	int single = join && joined_letter((widechar)CELL_SIGNS[cells[first] - CELL_BLANK],
			(widechar)CELL_SIGNS[cells[second] - CELL_BLANK]);
	int pair = !single && end == second + 1 && ueb_modifier(cells, i, 1);
	if (single) prints[second] |= PRINT_JOINED;
	prints[i] |= PRINT_MARK | (pair ? PRINT_PAIR : 0);
	for (int k = first; k < end; k++) {
		if (k > first && k < second) continue;
		bare->at = k;
		/* Removing the modifier may put a–j beside a number (§§6.3.1, 6.5.2). */
		if (k == first && number && is_digit_cell(cells[k]) && i > 0 &&
				(is_digit_cell(cells[i - 1]) || cells[i - 1] == CELL_256 || cells[i - 1] == CELL_2))
			put_cell(bare, CELL_56);
		if (k == second && join == 3 && !single) put_cell(bare, CELL_6);
		put_cell(bare, cells[k]);
		/* Where Unicode has no shared mark, give each letter its own. */
		if ((single && k == first) || (pair && k != first)) continue;
		bare->at = i;
		/* Dot 7 keeps liblouis from swallowing the place in a
		   six-dot contraction with neighbouring letters. */
		put_cell(bare, CELL_A | D7);
	}
	return end + 1 - i;
}

/* Whether print has a superscript (`is_raised`) or a subscript of all that `cells[i..end)` are: numbers, the signs of arithmetic and
   brackets, and letters. "ₛᵤₙ" has two of three, and is no more than "sun". */
static int
has_levels(const widechar *cells, int i, int end, int is_raised) {
	int is_number = 0;
	for (; i < end; i++) {
		is_number = cells[i] == CELL_3456 || (is_number && is_one_of(cells[i], "abcdefghij"));
		if (is_number || cells[i] == CELL_56) continue;
		if (cells[i] == CELL_5 && i + 1 < end && is_one_of(cells[i + 1], "6-7<>")) {
			i++;
		} else {
			widechar letter = is_letter_cell(cells[i]) ? (widechar)CELL_SIGNS[cells[i] - CELL_BLANK] : ' ';
			if (letter == ' ' || at_level(letter, is_raised) == letter) return 0;
		}
	}
	return 1;
}

/* The cell after ⠜, the end of the group that ⠣ begins at `cells[i]` (UEB 3.4), before `n` and the next blank; `i` for none.
   ⠐⠣ and ⠐⠜ are print's own brackets. */
static int
ueb_group_end(const widechar *cells, int i, int n) {
	for (int k = i + 1; k < n && cells[k] != CELL_BLANK; k++)
		if (cells[k] == CELL_345 && cells[k - 1] != CELL_5) return k + 1;
	return i;
}

/* Whether a raised or lowered number begins at `cells[i]`, or after the closing quotation marks and brackets there: "“word,”⁵"
   ⠦⠺⠕⠗⠙⠂⠴⠰⠔⠼⠑. */
static int
is_before_note_number(const widechar *cells, int i, int n) {
	for (;;) {
		widechar next = i + 1 < n ? cells[i + 1] : CELL_BLANK;
		if (i < n && (cells[i] == CELL_356 || cells[i] == CELL_3)) i++;
		else if (i < n && ((cells[i] == CELL_6 && next == CELL_356) || ((cells[i] == CELL_5 || cells[i] == CELL_46) && next == CELL_345))) i += 2;
		else return i + 2 < n && cells[i] == CELL_56 && (next == CELL_35 || next == CELL_26) && is_number_at(cells, i + 2, n);
	}
}

/*
 * Writes the cells of the sign at `cells[i]`, before `cells[n]`, to `bare` as liblouis reads them, and
 * notes in `modes` what the sign begins or ends, and in `prints` what print it and the cells it holds for have.
 * Returns how many cells it took; 0 for no such sign. A sign with nothing after it, as a list of signs shows
 * it, holds for nothing.
 */
static int
take_ueb_sign(const widechar *cells, int i, int n, ueb_modes *modes, unsigned char *prints, cell_list *bare) {
	widechar next = i + 1 < n ? cells[i + 1] : CELL_BLANK;
	widechar third = i + 2 < n ? cells[i + 2] : CELL_BLANK;
	int is_tripled = next == cells[i] && third == cells[i] && i + 3 < n && cells[i + 3] != CELL_BLANK;
	int stop, is_sign;
	bare->at = i;
	if (third == CELL_126 && (cells[i] == CELL_4 || cells[i] == CELL_45)) {
		int length = put_ueb_modified_group(cells, i, n, modes->number, prints, bare);
		if (length) return length;
	}
	if (cells[i] == CELL_6 || cells[i] == CELL_45) {
		int join = ueb_ligature_length(cells, i, n);
		if (join) {
			if (join == 3) put_cell(bare, CELL_6);
			prints[i + join] |= PRINT_JOINED;
			return join;
		}
	}
	switch (cells[i]) {
	case CELL_6:
		/* Not before a closing mark or another ⠠: Thai braille's ellipsis is ⠠⠠⠠ too. */
		if (is_tripled && cells[i + 3] != CELL_356 && !(cells[i + 3] == CELL_6 && !(i + 4 < n && cells[i + 4] == CELL_236))) {
			modes->capitals = 1;
			return 3;
		}
		if (next == CELL_3 && modes->capitals) {
			modes->capitals = 0;
			return 2;
		}
		return 0;
	case CELL_2:
	case CELL_23:
	case CELL_25:
	case CELL_235:
	case CELL_256:
		/* A mark before a note's number, "word,⁵" ⠺⠕⠗⠙⠂⠰⠔⠼⠑, is no "ea", "bb", "cc", or "ff", and ⠲
		   between a closing bracket and such a number is no "dis". */
		if (cells[i] == CELL_256 && (i == 0 || cells[i - 1] != CELL_345)) return 0;
		if (modes->grade != GRADE_2 || modes->number || !is_before_note_number(cells, i + 1, n)) return 0;
		put_cell(bare, CELL_56);
		put_cell(bare, cells[i]);
		return 1;
	case CELL_1246:
		/* "Bedford" ⠠⠃⠫⠿⠙, where liblouis read the two signs as those of a circle, "B○d". A shape begins with a blank or a mark. */
		if (next != CELL_FOR || i == 0 || !is_letter_cell(cells[i - 1]) || modes->number || modes->grade != GRADE_2) return 0;
		put_letters(bare, "ed");
		return 1;
	case CELL_45:
		if (next != CELL_236 && next != CELL_356) return 0;
		/* ⠘⠦ and ⠘⠴, where ⠦ and ⠴ would be something else (7.6.7 and 7.6.8). */
		prints[i] |= PRINT_QUOTE;
		prints[i + 1] |= PRINT_NOTHING;
		put_cells(bare, cells, i, i + 2);
		return 2;
	case CELL_56:
		if (next == CELL_56) {
			/* A passage in grade 1 is one of words in grade 1, each with its sign (`bare_ueb`). */
			modes->grade = is_tripled ? GRADE_1_PASSAGE : modes->grade == GRADE_2 ? GRADE_1_WORD : modes->grade;
			put_cells(bare, cells, i, i + 2);
			return is_tripled ? 3 : 2;
		}
		if (next == CELL_3 && (modes->grade != GRADE_2 || modes->number)) {
			modes->grade = GRADE_2;
			modes->number = 0;
			prints[i] |= PRINT_NOTHING;
			prints[i + 1] |= PRINT_NOTHING;
			put_cells(bare, cells, i, i + 2);
			return 2;
		}
		if (next != CELL_6 || !(third == CELL_236 || third == CELL_356 || third == CELL_2356)) return 0;
		/* A quotation mark that stands alone (7.6.10), which liblouis reads as "His", "Was", or "Were": the single ones
		   become an apostrophe, and the typed double one ⠘⠦. */
		if (third != CELL_2356) {
			put_cell(bare, CELL_3);
			return 3;
		}
		prints[i] |= PRINT_QUOTE;
		prints[i + 1] |= PRINT_NOTHING;
		put_cell(bare, CELL_45);
		bare->at = i + 1;
		put_cell(bare, CELL_236);
		return 3;
	case CELL_3456:
		if (next == CELL_3456 && third != CELL_BLANK) {
			modes->numbers = 1;
			return 2;
		}
		if (next == CELL_3 && modes->numbers) {
			modes->numbers = 0;
			return 2;
		}
		/* ⠼ is also in the signs of a transcriber's own typefaces, ⠈⠼⠂, where no digit comes after it. */
		if (is_digit_at(cells, i + 1, n)) modes->number = 1;
		if (next != CELL_256 || !is_digit_at(cells, i + 2, n)) return 0;
		modes->number = 1;
		/* ".375" ⠼⠲⠉⠛⠑ (6.4), which liblouis reads as "dis375": the point goes before the number sign. */
		put_cell(bare, CELL_56);
		put_cells(bare, cells, i + 1, i + 2);
		bare->at = i;
		put_cell(bare, CELL_3456);
		return 2;
	case CELL_35:
	case CELL_26:
		/* The signs of a superscript and a subscript, which grade 1 tells from "in" and "en" (3.24.1), and no second cell
		   of "*" ⠐⠔, "~" ⠈⠔, "^" ⠈⠢, "∃" ⠘⠢, or "ə" ⠸⠢ (3.3, 3.25, 3.6, and the list of symbols). */
		if (!(modes->number || modes->grade != GRADE_2 || (i > 0 && cells[i - 1] == CELL_56))) return 0;
		if (i > 0 && is_one_of(cells[i - 1], "@\"^._")) return 0;
		is_sign = next == CELL_5 && (third == CELL_235 || third == CELL_36);
		if (next != CELL_3456 && next != CELL_6 && next != CELL_126 && !is_sign && !is_letter_cell(next)) return 0;
		stop = next == CELL_3456 ? skip_ueb_number(cells, i + 1, n) : next == CELL_126 ? ueb_group_end(cells, i + 1, n) : i + 2 + is_sign;
		if (next == CELL_126 && stop == i + 1) return 0;
		/* liblouis has a sign "²" ⠰⠔⠼⠃ of its own, and "³", and reads them right alone. */
		if (cells[i] == CELL_35 && stop == i + 3 && is_one_of(third, "bc")) {
			if (i == 0 || cells[i - 1] != CELL_56) put_cell(bare, CELL_56);
			put_cells(bare, cells, i, i + 1);
			return 1;
		}
		/* Print has no raised or lowered fraction in one character: "81¾" would be another number. */
		for (int k = i + 1; k < stop; k++)
			if (cells[k] == CELL_34) return 0;
		/* liblouis reads the sign as "in" or "en", or in grade 1 as "9" or "5", and gives that to ⠰ before it. */
		prints[i] |= PRINT_NOTHING;
		if (i == 0 || cells[i - 1] != CELL_56) put_cell(bare, CELL_56);
		for (int k = i - 1; k >= 0 && cells[k] == CELL_56; k--) prints[k] |= PRINT_NOTHING;
		put_cells(bare, cells, i, i + 1);
		if (next != CELL_126 || has_levels(cells, i + 2, stop - 1, cells[i] == CELL_35))
			for (int k = i + 1; k < stop; k++) prints[k] |= cells[i] == CELL_35 ? PRINT_RAISED : PRINT_LOWERED;
		/* The braille grouping signs, which print has not. */
		if (next == CELL_126) prints[i + 1] = prints[stop - 1] = PRINT_NOTHING;
		if (next == CELL_3456 || next == CELL_126) {
			/* A second ⠰, which prints nothing, for liblouis's "²" would take the first digit of "²⁵", and ⠔⠣ is a sign of its
			   own there, which no print has. */
			bare->at = i + 1;
			put_cell(bare, CELL_56);
		}
		return 1;
	default:
		return 0;
	}
}

/*
 * Writes the cells `cells[0..n)` to `bare`, which has room for three in place of each, without the terminators of
 * emphasis (`ueb_terminator_at`), and with the signs of UEB (`reads_signs`) as `take_ueb_sign` writes them. A word of a
 * passage in grade 1 gets its own sign, and a number of a passage of numbers its own. Notes in `prints`,
 * a cell each, what print the cells have.
 */
static void
bare_ueb(const table_emphasis *emphasis, const widechar *cells, int n, int reads_signs, unsigned char *prints, cell_list *bare) {
	ueb_modes modes = {0};
	for (int i = 0, length; i < n; i += length) {
		length = ueb_terminator_at(emphasis, cells, i, n);
		if (length > 0) continue;
		if (reads_signs) length = take_ueb_sign(cells, i, n, &modes, prints, bare);
		for (int k = i; modes.capitals && k < i + (length > 0 ? length : 1); k++) prints[k] |= PRINT_CAPITAL;
		if (length > 0) continue;
		length = 1;
		if (cells[i] == CELL_BLANK || is_ueb_hyphen(cells, 0, i)) modes.number = 0;
		if (cells[i] == CELL_BLANK && modes.grade == GRADE_1_WORD) modes.grade = GRADE_2;
		if (modes.numbers && is_digit_cell(cells[i]) && !(i > 0 && (cells[i - 1] == CELL_56 || is_digit_cell(cells[i - 1]))) &&
				!(i > 1 && (cells[i - 1] == CELL_2 || cells[i - 1] == CELL_256) && is_digit_cell(cells[i - 2]))) {
			bare->at = i;
			put_cell(bare, CELL_3456);
		}
		put_cells(bare, cells, i, i + 1);
		if (cells[i] == CELL_BLANK && modes.grade == GRADE_1_PASSAGE && i + 1 < n && cells[i + 1] != CELL_BLANK && cells[i + 1] != CELL_56) {
			bare->at = i + 1;
			put_cell(bare, CELL_56);
			put_cell(bare, CELL_56);
		}
	}
}

/* The capital of `letter`, for the letters of Latin and Greek that UEB has signs for; any other character itself. */
static widechar
capital_of(widechar letter) {
	if ((letter >= 'a' && letter <= 'z') || (letter >= 0xE0 && letter <= 0xFE && letter != 0xF7) ||
			(letter >= 0x3B1 && letter <= 0x3C9 && letter != 0x3C2))
		return letter - 0x20;
	/* ā to ž come right after their capitals, which have even numbers, but from Ĺ to ň and from Ź to ž odd ones. */
	if ((letter >= 0x139 && letter <= 0x148) || (letter >= 0x179 && letter <= 0x17E)) return letter - (letter % 2 == 0);
	if ((letter >= 0x100 && letter <= 0x137 && letter != 0x131) || (letter >= 0x14A && letter <= 0x177)) return letter - letter % 2;
	return letter == 0x3C2 ? 0x3A3 : letter;
}

/* The one letter that `first` and `second` are when they are joined, "æ" or "œ"; 0 for others, which print
   joins in ways that have no letter of their own (4.3.1). */
static widechar
joined_letter(widechar first, widechar second) {
	int is_capital = first == 'A' || first == 'O';
	if (capital_of(second) != 'E') return 0;
	if (capital_of(first) == 'A') return is_capital ? 0xC6 : 0xE6;
	return capital_of(first) != 'O' ? 0 : is_capital ? 0x152 : 0x153;
}

/*
 * What `prints` says of the character `t->chars[k]`, the print of the cells `written` (`take_ueb_sign`). liblouis gives a
 * character the first of its cells, and signs before it that print nothing are among them, "R" ⠨⠶⠗ in italics. So
 * whether it is a capital or joined to the letter before is asked of them all, and the rest of the first alone.
 */
static unsigned
print_at(const translation *t, int k, const cell_list *written, const unsigned char *prints) {
	int at = t->input_pos[k];
	int next = k + 1;
	int end;
	unsigned says = written->places[at] >= 0 ? prints[written->places[at]] : 0;
	while (next < t->length && t->input_pos[next] == at) next++;
	end = next < t->length ? t->input_pos[next] : written->count;
	for (int i = at + 1; i < end; i++)
		if (written->places[i] >= 0) says |= prints[written->places[i]] & (PRINT_CAPITAL | PRINT_JOINED);
	return says;
}

/*
 * Gives each character of `t`, the print of the cells `written`, the print that `prints` says its cells have
 * (`print_at`). What a sign of several characters, liblouis's "\45/", is becomes one. The characters move, so
 * `t->output_pos` no longer fits; nothing reads it after this.
 */
static void
settle_ueb_print(translation *t, const cell_list *written, const unsigned char *prints, const widechar *cells) {
	int count = 0;
	int last = -1;
	for (int k = 0; k < t->length; k++) {
		unsigned says = print_at(t, k, written, prints);
		int is_same_cell = t->input_pos[k] == last;
		widechar print = t->chars[k];
		last = t->input_pos[k];
		if ((says & PRINT_NOTHING) || ((says & PRINT_QUOTE) && is_same_cell)) continue;
		if (says & PRINT_QUOTE) print = '"';
		if (says & (PRINT_RAISED | PRINT_LOWERED)) print = at_level(print, says & PRINT_RAISED);
		if (says & PRINT_CAPITAL) print = capital_of(print);
		if (says & PRINT_MARK) {
			if (is_same_cell) continue;
			print = ueb_modifier(cells, written->places[last], says & PRINT_PAIR);
			/* Keep the single letter ǣ in the text, as in §4.3.4. */
			if (print == 0x304 && count > 0 && (t->chars[count - 1] == 0xC6 || t->chars[count - 1] == 0xE6)) {
				t->chars[count - 1] = t->chars[count - 1] == 0xC6 ? 0x1E2 : 0x1E3;
				continue;
			}
			if (count > 0) t->typeform[k] = t->typeform[count - 1];
		}
		if ((says & PRINT_JOINED) && !is_same_cell && count > 0 && joined_letter(t->chars[count - 1], print) != 0) {
			t->chars[count - 1] = joined_letter(t->chars[count - 1], print);
			continue;
		}
		t->chars[count] = print;
		t->typeform[count] = t->typeform[k];
		t->input_pos[count++] = t->input_pos[k];
	}
	t->length = count;
}

/* MARK: - Reading UEB */

/* Gives `out` room for `count` cells, and their places. Returns 0 when there is no memory. */
static int
make_room(cell_list *out, size_t count) {
	memset(out, 0, sizeof *out);
	out->cells = malloc(count * sizeof *out->cells);
	out->places = malloc(count * sizeof *out->places);
	return out->cells != NULL && out->places != NULL;
}

/*
 * Writes the cells `cells[0..n)` as `read_ueb` has liblouis read their words, into
 * `*out`, whose cells and places the caller frees: with its signs as `bare_ueb` writes
 * them, whose notes on the print go into `prints`, and in contracted UEB with each word
 * rewritten (`fix_ueb_word`), but for those in grade 1. Returns 0 when there is no memory.
 */
static int
rewrite_ueb(const char *table, const table_emphasis *emphasis, const widechar *cells, int n, unsigned char *prints, cell_list *out) {
	cell_list bare;
	closing_brackets *left = NULL;
	int open = 0;
	int ok = make_room(&bare, 3 * (size_t)n + 1);
	memset(out, 0, sizeof *out);
	if (ok) bare_ueb(emphasis, cells, n, emphasis->has_letter_sign, prints, &bare);
	if (ok) left = malloc(((size_t)bare.count + 1) * sizeof *left);
	/* A cell becomes six at most, the letters of "enough". */
	ok = ok && left != NULL && make_room(out, (size_t)bare.count * 6 + 16);
	if (ok && emphasis->contracted) count_left_brackets(bare.cells, bare.count, left);
	for (int i = 0; ok && i < bare.count;) {
		int end = i;
		while (end < bare.count && bare.cells[end] != CELL_BLANK) end++;
		if (end == i)
			put_cells(out, bare.cells, i, ++end);
		else if (emphasis->contracted && !is_ueb_grade_1(bare.cells, i, end))
			fix_ueb_word(table, bare.cells, i, end, &open, left[i], out);
		else if (emphasis->rules == RULES_UEB)
			put_uncontracted_ueb_word(bare.cells, i, end, out);
		else
			put_cells(out, bare.cells, i, end);
		i = end;
	}
	/* The places were those in `bare`. */
	for (int k = 0; k < out->count; k++)
		if (out->places[k] >= 0) out->places[k] = bare.places[out->places[k]];
	free(bare.cells);
	free(bare.places);
	free(left);
	return ok;
}

/* Takes the gaps (`put_gap`) out of `t`, the print of the cells `written`: the spaces
   whose rule read one. A rule that wrote nothing before it is part of it. */
static void
drop_gaps(translation *t, const cell_list *written) {
	int count = 0;
	for (int k = 0; k < t->length; k++) {
		int next = k + 1 < t->length ? t->input_pos[k + 1] : written->count;
		int is_gap = 0;
		for (int i = t->input_pos[k]; t->chars[k] == ' ' && i < next && !is_gap; i++) is_gap = written->places[i] < 0;
		if (is_gap) continue;
		t->chars[count] = t->chars[k];
		t->typeform[count] = t->typeform[k];
		t->input_pos[count++] = t->input_pos[k];
	}
	t->length = count;
}

/*
 * Reads `cells[0..n)` back to print into `*result` with a table that writes
 * its emphasis in UEB's indicators (`read_braille`). liblouis reads them,
 * and its emphasis is kept, but it reads the cells just before a terminator
 * as if they could not end a word, the terminator being no space, so a
 * contraction that stands for a whole word there comes back as the letter
 * or part-word sign its cell also is: "people" (⠏) as "p", "Knowledge"
 * (⠠⠅) as "K", "can" (⠉) as "c", "his" (⠦) as a double quote, "were" (⠶)
 * as a prime, and "enough" (⠢) as "en" (review E1, October 21, 2026).
 *
 * So the braille is read twice: as it is, for the emphasis liblouis reads, which
 * each cell takes from the first character of its rule (liblouis's outputPos); and
 * as `rewrite_ueb` writes it, for the words: without the terminators, which no
 * longer part them from what follows, and with the misreadings of contracted UEB
 * mended (`fix_ueb_part`), and with the signs that say what the print of the cells after them
 * is (`take_ueb_sign`), which it is given then (`settle_ueb_print`). The characters take their
 * cells' emphasis (`give_cells_emphasis`). The indicators that begin emphasis stay for the second
 * reading, which takes them as indicators as the first did. A terminator's place
 * stays known through the cells' emphasis: "people's" (⠏⠄⠎), one rule, is split
 * where its italic ends. Braille that `rewrite_ueb` leaves as it is reads exactly as
 * before, from the first reading alone. Returns 1, or 0 when a translation fails.
 */
static int
read_ueb(const char *table, const table_emphasis *emphasis, const widechar *cells, int n,
		translation *result) {
	translation first;
	cell_list written = {0};
	formtype *bits = NULL;
	unsigned char *prints = calloc((size_t)n + 1, 1);
	int ok;
	memset(result, 0, sizeof *result);
	if (prints == NULL || !read_cells(table, emphasis->has_letter_sign, cells, n, &first)) {
		free(prints);
		return 0;
	}
	ok = rewrite_ueb(table, emphasis, cells, n, prints, &written);
	if (ok && (first.length == 0 ||
			(written.count == n && memcmp(written.cells, cells, (size_t)n * sizeof *cells) == 0))) {
		*result = first;
	} else {
		if (ok) bits = malloc(((size_t)written.count + 1) * sizeof *bits);
		ok = bits != NULL;
		for (int k = 0; ok && k < written.count; k++) {
			int at = written.places[k] >= 0 ? first.output_pos[written.places[k]] : -1;
			bits[k] = at >= 0 && at < first.length ? first.typeform[at] : 0;
		}
		ok = ok && read_kept_cells(table, emphasis->has_letter_sign, written.cells, bits, written.count, 0, result);
		if (ok) drop_gaps(result, &written);
		free_translation(&first);
	}
	if (ok) settle_ueb_print(result, &written, prints, cells);
	free(bits);
	free(prints);
	free(written.cells);
	free(written.places);
	return ok;
}

/*
 * Translates the braille `cells[0..n)` back to print into `*result`, as
 * `back` reads each record, reading its emphasis: through the pass of the
 * code the table writes its emphasis in (`read_ebae`, `read_ueb`), or
 * through liblouis alone, American and British braille with its initials in
 * capitals rewritten first (`sign_dotted_letters`). `result->typeform` holds the table's bits of
 * every class; the caller keeps those of the readable ones. Returns 1, or
 * 0 when a translation fails.
 */
static int
read_braille(const char *table, const table_emphasis *emphasis, const widechar *cells, int n,
		translation *result) {
	int has_initials = emphasis->rules == RULES_AMERICAN || emphasis->rules == RULES_BRITISH;
	/* A command can itself look like initials or any other literary sign.
	   Protect it first. Keep eight-dot input free of our own cells. */
	int ebae = uses_code(emphasis, CODE_EBAE);
	int signs = ebae && emphasis->signs_numbers && has_six_dots(cells, n);
	widechar *computer = signs ? write_computer_braille(cells, n, &n) : NULL;
	if (computer != NULL) cells = computer;
	widechar *signed_cells = has_initials ? rewrite_words(cells, n, 0, sign_dotted_letters, &n) : NULL;
	int ok;
	if (signed_cells != NULL) cells = signed_cells;
	if (ebae) {
		int count = n;
		widechar *fixed = fix_ebae_cells(emphasis, cells, n, signs, &count);
		ok = read_ebae(table, emphasis, fixed != NULL ? fixed : cells, count, result);
		if (ok && signs) place_own_cells(result);
		free(fixed);
	} else if (uses_code(emphasis, CODE_UEB)) {
		ok = read_ueb(table, emphasis, cells, n, result);
	} else {
		ok = translate(table, 0, cells, NULL, n, 1, result);
	}
	free(signed_cells);
	free(computer);
	return ok;
}

/* MARK: - Writing American and British braille */

/*
 * What liblouis 3.39.0's American (EBAE) and British tables write wrongly is
 * put right here, in each record after they have written it (B169, December
 * 21, 2026). `mend_cells` goes over the print and the cells together, by the
 * character each cell came from, and changes nothing but what is listed.
 * UEB has a step of its own (`mend_ueb_cells`). Other tables can need
 * six-dot signs in an address (`mend_computer_addresses`). The rules
 * are cited from English Braille, American Edition
 * (BANA, 1994), the Library of Congress's Instruction Manual for Braille
 * Transcribing (2009, "the manual"), and British Braille (Braille Authority
 * of the United Kingdom, 2004).
 *
 * The letter sign ⠰. The letters a to j are the digits' cells, so letters
 * need it where a number sign still holds: "5a" is ⠼⠑⠰⠁, and ⠼⠑⠁ is "51". A
 * word is spelled out after it, for the sign "precludes the use of
 * contractions" (British 5.6.12; the manual, 6.1g and 12.3b).
 * - Right after a number any letters have it (Rule II.12.a(1), "22B" ⠼⠃⠃⠰⠠⠃),
 *   but not before a capital sign in British braille (5.6.8, "25B" ⠼⠃⠑⠠⠃), nor
 *   an ending, "4th" or "911ed" (`is_ending`). liblouis leaves it out before
 *   the words that begin with "a" ("10am"), a capital A, I, or O, an o or an s
 *   in British braille ("8oz", "10sec"), and, uncontracted, a letter with a
 *   full stop after it; and it takes the first letters of others for an
 *   ending: "1This" came out as ⠼⠁⠰⠹⠊⠎, "1?is", and "3stage" as 3/175.
 * - "Neither the hyphen nor the slash terminates the effect of the number
 *   indicator" (the manual, 12.3b), nor does a comma or a colon (17.5a). So a
 *   letter or a group of letters has the sign there too, "4-H" and "46-TH"
 *   (`is_letter_group`), and any letters after a slash (12.1d(3), "24/DPS"),
 *   but a word after a hyphen only when "all of the letters of the word could
 *   be misread as a number" (12.3c): "300-cab" ⠼⠉⠚⠚⠤⠰⠉⠁⠃, not "40-acre".
 *   "12-can" is ⠼⠁⠃⠤⠉⠁⠝, for its wordsign ⠉ would be a 3 and ⠰⠉ a "c".
 *   liblouis signs only some single letters there.
 * - British braille's number sign holds over no hyphen (6.1.3, "8-cab"
 *   ⠼⠓⠤⠉⠁⠃), and a single letter there has the sign, a capital too ("3-D", as
 *   "T-shirt" in 5.6.7, and "7/A", as "I/O" in 5.6.2). But before 2004 it did
 *   hold, so TextMouth reads one or two such letters, or no more than the
 *   number has digits, as a number (`BritishBraille`). Those have the sign,
 *   and longer words don't.
 *
 * The pound sign in American braille (`put_pound`): liblouis writes the
 * number sign for it, so "£5" was ⠼⠼⠑, "#5", and "the £" ended in "ble".
 *
 * The marks . , ; : ! ? inside a word in American braille (`put_mark`): each
 * has one cell, wherever it stands (Rule I), "a.m." ⠁⠲⠍⠲ and "Y.W.C.A."
 * ⠠⠽⠲⠠⠺⠲⠠⠉⠲⠠⠁⠲ (the manual, 13.2). Before a letter liblouis writes the cells of
 * computer braille, ⠨ ⠠ ⠰ ⠈⠒ ⠈⠖ ⠹, so that its uncontracted "a.m." read as "aµ.",
 * and before a number after letters a decimal point, for the full stop of
 * "p.12" ⠏⠲⠼⠁⠃ (17.5a). Web addresses, which it writes in computer braille,
 * keep those cells.
 *
 * The blank between word signs (`stand_apart`). "The word signs "a," "and,"
 * "for," "of," "the," and "with" should follow one another without a space
 * between" (Rule XI.37; British 8.2.7), "a cat of the" ⠁⠀⠉⠁⠞⠀⠷⠮. liblouis joins
 * them to any "a" that begins what comes next, no word at all: "the a.m."
 * was ⠮⠁⠲⠍⠲, "theaddm.", and "the a's" ⠮⠁⠄⠎. In British braille "a space should
 * be left between such words when one of them is part of a hyphenated compound
 * word", "the with-profits scheme". American braille has no such rule.
 *
 * The double capital sign ⠠⠠ (`put_capitals`). It "should not be repeated after
 * the hyphen or apostrophe" (Rule II.9.b), "O'CONNOR" ⠠⠠⠕⠄⠒⠝⠕⠗ and "SELF-MADE"
 * ⠠⠠⠎⠑⠇⠋⠤⠍⠁⠙⠑. In British braille it holds over apostrophes, "HENRY'S", but not
 * over a hyphen, "LEFT-HAND" (5.2.3). liblouis repeats it after both, and has ⠠
 * before a single letter, "KING'S" ⠠⠠⠅⠬⠄⠠⠎. And "when in print a hyphen follows
 * [a] capitalized portion of a word, the termination sign must be inserted
 * before the hyphen" (Rule II.11), "DO-ing" ⠠⠠⠙⠕⠠⠄⠤, but not where a capital sign
 * follows, "NYU-Albany" ⠠⠠⠝⠽⠥⠤⠠⠁⠇⠃⠁⠝⠽ (the manual, 13.2a).
 *
 * "Com" (`spell_com`). Its sign ⠤ "must never be used in contact with a hyphen, a
 * dash, or an apostrophe, even when a composition sign intervenes" (Rule XIII.44).
 * British braille has the same rule (8.4.20), and there too a capital sign "does not
 * affect the use of adjacent contractions" (5.2.15): "now—come" ⠝⠪⠤⠤⠉⠕⠍⠑ and
 * "anti-Communist" ⠁⠝⠞⠊⠤⠠⠉⠕⠍⠍⠥⠝⠊⠌. liblouis's tables know "-com" alone. The
 * American one makes two cells of three ⠤, so that "now—come" read "now -- every"
 * (B324), and the British one wrote all three, a longer dash and "every".
 *
 * The apostrophe ⠄ and the single quotation marks ⠠⠦ and ⠴⠄ (`put_quote`): see
 * `settle_quotes`, which tells them apart in the print. liblouis's British
 * tables write ⠴⠄ for every ’, "'Twas" ⠴⠄⠠⠞⠺⠁⠎, and its American ones ⠄. A number's
 * apostrophe goes after its sign, "'59" ⠼⠄⠑⠊ (Rule II.8, the manual, 3.2b;
 * British 6.1.2).
 */

/* "£" in print. */
#define POUND_SIGN 0xA3

/* "µ" in print, the sign of a unit. */
#define MICRO_SIGN 0xB5

/* "…" in print. */
#define ELLIPSIS 0x2026

/* The typeset single quotation marks, of which the closing one is the apostrophe too. */
#define OPENING_QUOTE 0x2018
#define CLOSING_QUOTE 0x2019
#define CLOSING_DOUBLE_QUOTE 0x201D

/* A word of print, or one other character, `print[i..next)`, and the cells
   `chars[start..end)` that liblouis wrote for it. */
typedef struct {
	int i;
	int next;
	int start;
	int end;
} print_piece;

/* Whether `c` is a digit of print. */
static int
is_print_digit(widechar c) {
	return c >= '0' && c <= '9';
}

/* The fraction "1/2" and so on that the character `c` is, or NULL. */
static const char *
fraction_of(widechar c) {
	static const char *const latin[] = {"1/4", "1/2", "3/4"};
	static const char *const others[] = {"1/7", "1/9", "1/10", "1/3", "2/3", "1/5", "2/5", "3/5", "4/5", "1/6", "5/6", "1/8", "3/8", "5/8", "7/8"};
	if (c >= 0xBC && c <= 0xBE) return latin[c - 0xBC];
	return c >= 0x2150 && c <= 0x215E ? others[c - 0x2150] : NULL;
}

/* Whether `c` is a letter of print, with an accent or without. */
static int
is_print_letter(widechar c) {
	return ((c | 0x20) >= 'a' && (c | 0x20) <= 'z') || (c >= 0xC0 && c < 0x250 && c != 0xD7 && c != 0xF7);
}

/* Whether `c` is "µ", the sign of a unit or the Greek letter. */
static int
is_micro(widechar c) {
	return c == MICRO_SIGN || c == 0x3BC;
}

/* Whether `c` is a letter or a digit of print. */
static int
is_word_character(widechar c) {
	return is_print_letter(c) || is_print_digit(c);
}

/* Whether `print[start..end)` is one of the lowercase words of `list`, which has a space before and after each. */
static int
is_listed(const widechar *print, int start, int end, const char *list) {
	char word[12] = " ";
	size_t length = 1;
	if (end <= start || end - start > (int)sizeof word - 3) return 0;
	for (int k = start; k < end; k++) {
		if (print[k] > 'z') return 0;
		word[length++] = (char)(print[k] | 0x20);
	}
	word[length] = ' ';
	return strstr(list, word) != NULL;
}

/* Whether `c` is a letter of Roman numerals in capitals. */
static int
is_numeral_letter(widechar c) {
	return c >= 'C' && c <= 'X' && strchr("IVXLCDM", (int)c) != NULL;
}

/* Whether `a` and `b` are the same letter a to z, in either case. */
static int
is_same_letter(widechar a, widechar b) {
	return is_print_letter(a) && a <= 'z' && (a | 0x20) == (b | 0x20);
}

/* Whether `c` is an apostrophe of print, typed or typeset. */
static int
is_apostrophe(widechar c) {
	return c == '\'' || c == CLOSING_QUOTE;
}

/* Whether `c` is a blank of print. */
static int
is_print_blank(widechar c) {
	return c <= ' ' || c == 0xA0 || (c >= 0x2000 && c <= 0x200A);
}

/* Whether `c` is a hyphen of print, of which two are a dash. */
static int
is_print_hyphen(widechar c) {
	return c == '-' || c == 0x2010 || c == 0x2011;
}

/* Whether `c` is a hyphen or a dash of print. */
static int
is_print_dash(widechar c) {
	return c == '-' || (c >= 0x2010 && c <= 0x2015);
}

/* Whether `c` parts two words of print: a blank, a hyphen, or a dash. */
static int
is_print_gap(widechar c) {
	return is_print_blank(c) || is_print_dash(c);
}

/* Whether `c` is an opening bracket of print, or an opening quotation mark, which a typed one may not be. */
static int
is_opening_mark(widechar c) {
	return c == '(' || c == '[' || c == '{' || c == 0x2018 || c == 0x201C || c == 0xAB || c == 0x2039 || c == 0x201A || c == 0x201E;
}

/*
 * Whether a word begins after `c` of print: a blank, a hyphen, a dash, a slash,
 * or an opening bracket or quotation mark. The cells don't tell, for liblouis
 * writes no blank beside a dash: "on -- .cat" is ⠕⠝⠤⠤⠨⠉⠁⠞.
 */
static int
begins_word(widechar c) {
	return is_print_gap(c) || c == '/' || is_opening_mark(c);
}

/* Whether the hyphen of a compound is at `print[i]`, and no dash of several hyphens. */
static int
is_compound_hyphen(const widechar *print, int i, int count) {
	return i >= 0 && i < count && is_print_hyphen(print[i]) && (i == 0 || !is_print_hyphen(print[i - 1])) &&
			(i + 1 == count || !is_print_hyphen(print[i + 1]));
}

/*
 * The end of the word that begins at `print[i]`, its letters and the
 * apostrophes between them, since liblouis writes "can't" ⠉⠄⠞ all at once;
 * `i` when no letter is there.
 */
static int
word_end(const widechar *print, int i, int count) {
	while (i < count && is_print_letter(print[i])) {
		i++;
		if (i + 1 < count && is_apostrophe(print[i]) && is_print_letter(print[i + 1])) i++;
	}
	return i;
}

/*
 * How the word at `print[i]`, whose cells go after `out`, follows a number:
 * CELL_3456 right after its last digit or a fraction, or the last cell of the one
 * mark between them; CELL_BLANK where no number is, or one in the lowered digits
 * of computer braille.
 */
static widechar
cell_after_number(const widechar *print, int i, const cell_list *out) {
	const widechar *cells = out->cells;
	int n = out->count;
	int is_fraction = i > 0 && n > 0 && fraction_of(print[i - 1]) != NULL;
	int has_mark = i > 0 && !is_print_digit(print[i - 1]);
	int is_slash = has_mark && n > 1 && joint_length(cells, n - 2, n) == 2;
	int digit = i - 1 - has_mark;
	int cell = n - 1 - has_mark - is_slash;
	if (is_fraction) return CELL_3456;
	if (digit < 0 || cell < 0 || !is_print_digit(print[digit]) || !is_digit_cell(cells[cell])) return CELL_BLANK;
	return has_mark ? cells[n - 1] : CELL_3456;
}

/* Whether `word` is an ordinal's ending in print, "st", "nd", "rd", or "th", in capitals too. */
static int
is_ordinal_ending(const widechar *print, print_piece word) {
	static const widechar endings[][2] = {{'s', 't'}, {'n', 'd'}, {'r', 'd'}, {'t', 'h'}};
	if (word.next - word.i != 2) return 0;
	for (size_t k = 0; k < sizeof endings / sizeof endings[0]; k++)
		if ((print[word.i] | 0x20) == endings[k][0] && (print[word.i + 1] | 0x20) == endings[k][1]) return 1;
	return 0;
}

/*
 * Whether `word`, the cells `cells[word.start..stop)` right after a number,
 * stays as liblouis wrote it: one contraction alone or with an s, as in "4th",
 * "911ed" and "10ers" (Rule VII.29; the manual, 6.1g), or letters that it gave
 * no sign, "2nd", "3rd", and in British braille the s of "1930s" (4.1.2), but
 * not that of "10sec". No cells at all are a word that a sign of emphasis
 * parts from the number.
 */
static int
is_ending(const widechar *print, print_piece word, const widechar *cells, int stop) {
	int start = word.start;
	int is_signed = start < stop && cells[start] == CELL_56;
	widechar first;
	start += is_signed;
	if (start == stop) return 1;
	first = cells[start];
	/* "in" is the unit, and never contracted: "6in" ⠼⠋⠰⠊⠝ (the manual, 13.2c). */
	if (first == CELL_6 || first == CELL_35) return 0;
	if (is_letter_cell(first))
		return !is_signed && ((stop - start == 1 && first == letter_cell('s')) || is_ordinal_ending(print, word));
	return stop - start == 1 || (stop - start == 2 && cells[start + 1] == letter_cell('s'));
}

/* Whether one of the letters `print[start..end)` is in `vowels`, or has an accent. */
static int
has_vowel(const widechar *print, int start, int end, const char *vowels) {
	for (int k = start; k < end; k++)
		if (!is_apostrophe(print[k]) && (print[k] > 'z' || strchr(vowels, (int)(print[k] | 0x20)) != NULL)) return 1;
	return 0;
}

/*
 * Whether `word` is one letter, or in American braille a group of letters that
 * is no word, for it has no vowel: "46-TH", "78-stp", "35-mm" (the manual,
 * 12.3b). British braille's number sign ends at a hyphen, and only a single
 * letter has the sign there (5.6.2).
 */
static int
is_letter_group(int rules, const widechar *print, print_piece word) {
	return word.next - word.i == 1 || (rules == RULES_AMERICAN && !has_vowel(print, word.i, word.next, "aeiouy"));
}

/*
 * Whether the word `cells[start..stop)` needs a letter sign after the mark
 * whose last cell is `mark` and a number that ends in `digits` digits, by the
 * comment above; `is_group` says that it is no word (`is_letter_group`). What
 * reads a word after a hyphen back, `reads_as_number`, tells whether it could
 * be a number.
 */
static int
needs_sign_after_mark(int rules, widechar mark, int digits, const widechar *cells, int start, int stop, int is_group) {
	int is_british = rules == RULES_BRITISH;
	int first = start;
	int digit_cells = 0;
	while (first < stop && cells[first] == CELL_6) first++;
	/* No contraction that begins a word can be misread, nor what has liblouis's own sign. */
	if (first == stop || (!is_group && (!is_letter_cell(cells[first]) || (is_british && first > start)))) return 0;
	switch (mark) {
	case CELL_2:
	case CELL_25:
		return is_group || is_digit_cell(cells[start]);
	case CELL_34:
		if (!is_british) return 1;
		break;
	case CELL_36:
		while (is_digit_at(cells, start + digit_cells, stop)) digit_cells++;
		if (is_british && digit_cells > 2 && digit_cells > digits) return 0;
		break;
	default:
		return 0;
	}
	return is_group || reads_as_number(cells, start, stop, 1);
}

/*
 * How many capital signs `word` has, 0 to 2, when it can be spelled letter by
 * letter in place of its cells: its letters are a to z, all lowercase, all
 * capitals, or with the first one a capital, and its cells are its own, for
 * they begin with its first letter and the next character's come after them.
 * -1 for any other word.
 */
static int
capitals_when_spelled(const widechar *print, int count, const translation *t, print_piece word) {
	int next = word.end < t->length ? t->input_pos[word.end] : count;
	int letters = 0;
	int capitals = 0;
	if (word.start == word.end || t->input_pos[word.start] != word.i || next != word.next) return -1;
	for (int k = word.i; k < word.next; k++) {
		if (is_apostrophe(print[k])) continue;
		if (print[k] > 'z') return -1;
		letters++;
		capitals += print[k] < 'a';
	}
	if (capitals <= 1) return capitals == 0 || print[word.i] < 'a' ? capitals : -1;
	return capitals == letters ? 2 : -1;
}

/*
 * Writes `word` to `out` with a letter sign, and spelled out, where it follows
 * a number and its cells could be misread; `after` tells how it follows
 * (`cell_after_number`). Returns 0, with nothing written, for a word that
 * stays as liblouis wrote it.
 */
static int
put_signed_word(int rules, const widechar *print, int count, const translation *t, print_piece word, widechar after, cell_list *out) {
	const widechar *cells = t->chars;
	int is_group = is_letter_group(rules, print, word);
	int is_joined = after == CELL_3456;
	int sign = out->count;
	int stop = word.start;
	int digits = 0;
	int capitals, has_sign;
	/* Signs of emphasis stand between blanks, before the word or after it. */
	while (stop < word.end && cells[stop] != CELL_BLANK) stop++;
	capitals = stop == word.end ? capitals_when_spelled(print, count, t, word) : -1;
	for (int k = word.i - 2; k >= 0 && is_print_digit(print[k]); k--) digits++;
	if (is_joined ? capitals <= 0 && is_ending(print, word, cells, stop)
				  : !needs_sign_after_mark(rules, after, digits, cells, word.start, stop, is_group))
		return 0;
	if (capitals < 0) {
		/* An accent, "McD", or emphasis: the cells stay. A sign would make a letter of a wordsign. */
		int is_wordsign = !is_joined && stop - word.start < word.next - word.i;
		int is_capital = rules == RULES_BRITISH && cells[word.start] == CELL_6;
		if (cells[word.start] != CELL_56 && !is_capital && !is_wordsign) put_cell(out, CELL_56);
		put_cells(out, cells, word.start, word.end);
		return 1;
	}
	if (is_joined && capitals == 2 && is_ordinal_ending(print, word)) {
		/* "5TH" is ⠼⠑⠠⠠⠹, where liblouis writes ⠼⠑⠰⠠⠹, "5Th". */
		while (word.start < stop && (cells[word.start] == CELL_56 || cells[word.start] == CELL_6)) word.start++;
		put_cell(out, CELL_6);
		put_cell(out, CELL_6);
		put_cells(out, cells, word.start, word.end);
		return 1;
	}
	has_sign = rules == RULES_AMERICAN || capitals == 0 || !is_joined;
	if (has_sign) put_cell(out, CELL_56);
	for (int k = 0; k < capitals; k++) put_cell(out, CELL_6);
	for (int k = word.i; k < word.next; k++)
		put_cell(out, is_apostrophe(print[k]) ? CELL_3 : letter_cell((char)(print[k] | 0x20)));
	/* "can" needs no sign once it is spelled. */
	if (has_sign && !is_joined && !needs_sign_after_mark(rules, after, digits, out->cells, sign + 1, out->count, is_group)) {
		out->count--;
		memmove(out->cells + sign, out->cells + sign + 1, (size_t)(out->count - sign) * sizeof(widechar));
	}
	return 1;
}

/* Whether `c` is a capital letter of print, with an accent of Latin-1 or without. */
static int
is_print_capital(widechar c) {
	return (c >= 'A' && c <= 'Z') || (c >= 0xC0 && c <= 0xDE && c != 0xD7);
}

/*
 * The end of the capitals that begin at `print[i]` and have one ⠠⠠, by the rule
 * in the comment above: letters, the apostrophes between them, and in American
 * braille the hyphens of a compound. `i` for a single letter, or letters that
 * single hyphens part ("D-A-R" has ⠠ before each; the manual, 13.4), for Roman
 * numerals with a hyphen, which each have their own sign ("V-VI", Rule
 * VII.30.a), and for capitals that go on with a lowercase letter, a digit, or
 * a mark inside a word: where they do after a hyphen, "BBC-funded", they end
 * before it.
 */
static int
capitals_end(int rules, const widechar *print, int i, int count) {
	int end = i;
	/* The last hyphen that whole capitals stand before; `i` for none. */
	int hyphen = i;
	int letters = 0;
	int is_word = 0;
	int is_numeral = 1;
	int has_hyphen = 0;
	widechar next;
	for (; end < count; end++) {
		int is_hyphen = rules == RULES_AMERICAN && is_compound_hyphen(print, end, count);
		if (is_print_capital(print[end])) {
			is_word = is_word || ++letters > 1;
			is_numeral = is_numeral && is_numeral_letter(print[end]);
		} else if (end + 1 < count && (is_hyphen ? is_print_letter(print[end + 1]) : is_apostrophe(print[end]) && is_print_capital(print[end + 1]))) {
			has_hyphen = has_hyphen || is_hyphen;
			if (is_hyphen && is_word) hyphen = end;
			if (is_hyphen) letters = 0;
		} else {
			break;
		}
	}
	next = end < count ? print[end] : ' ';
	if (is_numeral && has_hyphen) return i;
	if (is_print_letter(next) || is_print_digit(next)) return hyphen;
	if (is_print_hyphen(next) || is_apostrophe(next)) return is_word ? end : i;
	if (end + 1 < count && !is_print_gap(next) && next != '/' && (is_print_letter(print[end + 1]) || is_print_digit(print[end + 1]))) return hyphen;
	return is_word ? end : i;
}

/*
 * The end of the initials in capitals that begin at `print[i]`, "B.B.C." or "S.W.", two
 * letters at least with a full stop after each but the last of three; `i` where a word or a small letter is among
 * them, "B.Sc." and "M.P.s". British braille has one ⠠⠠ for them all, ⠠⠠⠃⠲⠃⠲⠉⠲ (5.2.3
 * and 7.1.6), and American braille ⠠ before each (the manual, 13.2). "O.S.", which could be
 * read as "ODDS" (`are_around_dd`), keeps ⠠ before each, as an abbreviation that "could be
 * read as a shortform" does (7.1.5).
 */
static int
initials_end(const widechar *print, int i, int count) {
	int end = i;
	while (end + 1 < count && print[end] >= 'A' && print[end] <= 'Z' && print[end + 1] == '.') end += 2;
	if (end < count && print[end] >= 'A' && print[end] <= 'Z') end++;
	if (end - i < 4 || (end < count && is_print_letter(print[end]))) return i;
	return end - i == 4 && are_around_dd((char)(print[i] | 0x20), (char)(print[i + 2] | 0x20)) ? i : end;
}

/* The capitals that one ⠠⠠ stands for, `print[start..end)` (`capitals_end`), and where that ⠠⠠ is in what is
   written; `start` is -1 where there are none. */
typedef struct {
	int start;
	int end;
	int sign;
} capital_range;

/*
 * Moves `capitals` to those that begin in `word`, if any: at its first letter,
 * or after its last lowercase one, "McGRAW-HILL". A part of a compound begins
 * none, for ⠠⠠ would have stood before the whole.
 */
static void
find_capitals(int rules, const widechar *print, int count, print_piece word, capital_range *capitals) {
	int start = word.next;
	int end;
	if (word.i < capitals->end) return;
	*capitals = (capital_range){-1, 0, 0};
	while (start > word.i && (is_print_capital(print[start - 1]) || is_apostrophe(print[start - 1]))) start--;
	if (start == word.next || !is_print_capital(print[start])) return;
	if (start == word.i && word.i > 0) {
		widechar before = print[word.i - 1];
		if (rules == RULES_AMERICAN && is_compound_hyphen(print, word.i - 1, count)) return;
		if (!begins_word(before) && !is_apostrophe(before) && before != '"') return;
	}
	end = rules == RULES_BRITISH && start == word.i ? initials_end(print, start, count) : start;
	if (end == start) end = capitals_end(rules, print, start, count);
	if (end > start) *capitals = (capital_range){start, end, 0};
}

/* Whether ⠠⠠ still holds at the end of `out`: no blank has come since, as those around a sign of underlining do. */
static int
holds_capitals(const cell_list *out, const capital_range *capitals) {
	int k = capitals->sign;
	while (k < out->count && out->cells[k] != CELL_BLANK) k++;
	return k == out->count;
}

/*
 * Writes the cells of `word` to `out`, with ⠠⠠ where `capitals` begin and no
 * capital sign after their apostrophes and hyphens. liblouis's letter sign
 * goes with the one after an apostrophe, but the letter of "PLAN-B" keeps both.
 * The ⠠ of ⠠⠄, the end of underlining, is no capital sign, nor is a cell after
 * letters of its own place, the ⠰ of "portion" ⠏⠕⠗⠰⠝, which one rule writes, and the
 * ⠠ of "information" after a stammer. The letter `print[sign]` has a letter sign, -1 for
 * none, and no other one right after an apostrophe has, "fo'c's'le" (British ⠋⠕⠄⠰⠉⠄⠎⠄⠇⠑).
 */
static void
put_capitals(const widechar *print, const translation *t, print_piece word, capital_range *capitals, int sign, cell_list *out) {
	int written = -1;  /* the place whose letters have begun */
	int is_signed = 0;  /* whether the letter sign of `print[sign]` is written */
	for (int k = word.start; k < word.end; k++) {
		int i = t->input_pos[k];
		int is_sign = i != written && (t->chars[k] == CELL_56 || (t->chars[k] == CELL_6 && !(k + 1 < word.end && t->chars[k + 1] == CELL_3)));
		int is_later = is_sign && i > capitals->start && i < capitals->end && !is_print_letter(print[i - 1]) &&
				holds_capitals(out, capitals);
		/* liblouis's letter sign after an apostrophe, and the one that is written here. */
		int is_dropped = t->chars[k] == CELL_56 && ((is_sign && i == sign) || (k > word.start && t->chars[k - 1] == CELL_3));
		if (!is_sign) written = i;
		if (is_later && t->chars[k] == CELL_56 && is_print_hyphen(print[i - 1])) {
			put_cells(out, t->chars, k, word.end);
			return;
		}
		if (i == sign && !is_signed && (is_sign || t->chars[k] == letter_cell((char)(print[i] | 0x20)))) {
			put_cell(out, CELL_56);
			is_signed = 1;
		}
		if (is_sign && i == capitals->start && t->chars[k] == CELL_6) {
			/* The first of one or two signs brings both. */
			if (k > word.start && t->chars[k - 1] == CELL_6) continue;
			capitals->sign = out->count;
			put_cells(out, (const widechar[]){CELL_6, CELL_6}, 0, 2);
		} else if (!is_later && !is_dropped) {
			put_cell(out, t->chars[k]);
		}
	}
}

/*
 * Whether `word` is a letter that means a letter and 's, "p's and q's" ⠰⠏⠄⠎ ⠯
 * ⠰⠟⠄⠎ (Rule II.12.a(4); British 4.1.2). Not "I's", which is more often "I is",
 * nor the end of "'e's", "S&Y's", "Mr/s's" (Rule II.12.b(1)), or "AIFF-C's", whose
 * `capitals` hold on.
 */
static int
is_letter_with_s(const widechar *print, print_piece word, const capital_range *capitals) {
	widechar before = word.i > 0 ? print[word.i - 1] : ' ';
	return word.next == word.i + 3 && !(capitals->start < word.i && word.i < capitals->end) && print[word.i] <= 'z' && print[word.i] != 'I' && print[word.i + 1] == '\'' &&
			(print[word.i + 2] | 0x20) == 's' && before != '/' && (begins_word(before) || before == '"');
}

/* Whether the word that a hyphen joins to `word` has one cell, a letter's or "ch" and the like, in the contracted braille `t`,
   "A-do" ⠠⠁⠤⠙ and "A-LIKE" ⠠⠠⠁⠤⠇: after a letter sign it would be that letter, or those two. */
static int
is_joined_to_word_sign(const widechar *print, int count, const translation *t, print_piece word) {
	int sign = word.end + 1;
	if (word.next + 2 >= count || !is_print_letter(print[word.next + 2]) || word.end >= t->length || t->chars[word.end] != CELL_36) return 0;
	while (sign < t->length && t->chars[sign] == CELL_6) sign++;
	if (sign >= t->length || !(is_letter_cell(t->chars[sign]) || digraph_letters(t->chars[sign]) != NULL)) return 0;
	/* Only marks after it, and no "ea" and "m" as in "A-team" ⠠⠁⠤⠞⠂⠍. */
	for (sign++; sign < t->length && t->chars[sign] != CELL_BLANK && t->chars[sign] != CELL_36; sign++)
		if (is_upper_sign(t->chars[sign])) return 0;
	return 1;
}

/*
 * Whether the a, i, or o `print[word.i]`, which one hyphen joins to more, means a letter,
 * "a-j", "A-frame", "Triple-A", and no word, "three-a-day", "A-hunting", "I-told-you-so".
 */
static int
is_joined_letter(const widechar *print, int count, print_piece word) {
	int is_before = is_compound_hyphen(print, word.next, count);
	int start = is_before ? word.next + 1 : word.i - 1;
	int end = start;
	if (is_before && is_compound_hyphen(print, word.i - 1, count)) return 0;
	while (is_before && end < count && is_print_letter(print[end])) end++;
	while (!is_before && start > 0 && is_print_letter(print[start - 1])) start--;
	if (start == end || is_compound_hyphen(print, is_before ? end : start - 1, count) || is_same_letter(print[word.i], print[start])) return 0;
	if (end - start == 1) return 1;
	return print[word.i] == 'O' || (print[word.i] == 'A' && !(is_before && end - start > 3 && print[end - 3] == 'i' && print[end - 1] == 'g'));
}

/* Whether a word or a quotation begins after `print[i - 1]`. */
static int
begins_quotation(const widechar *print, int i) {
	return i == 0 || begins_word(print[i - 1]) || print[i - 1] == '"';
}

/*
 * Whether `print[i]` is in a web address or a file name that liblouis's American
 * and British tables write in computer braille, for one of these is in it
 * (`compbrl`), up to 200 characters on either side.
 */
static int
is_in_address(const widechar *print, int i, int count) {
	enum { REACH = 200 };
	int start = i;
	int end = i;
	while (start > 0 && i - start < REACH && !is_print_blank(print[start - 1])) start--;
	while (end < count && end - i < REACH && !is_print_blank(print[end])) end++;
	for (int k = start; k < end; k++) {
		for (size_t j = 0; j < sizeof ADDRESS_SIGNS / sizeof ADDRESS_SIGNS[0]; j++) {
			const char *sign = ADDRESS_SIGNS[j];
			int length = 0;
			while (sign[length] != '\0' && k + length < end && (print[k + length] | 0x20) == (widechar)(sign[length] | 0x20)) length++;
			if (sign[length] == '\0') return 1;
		}
	}
	return 0;
}

/*
 * Whether the letter `word` is one of single letters with full stops between them, as in
 * "a.m.", "B.B.C", and "B.Sc.", which begin a word, not as in the file name "a_b.c"; or a
 * capital with a full stop after other letters with one, the "D" of "Ph.D.".
 */
static int
is_dotted_letter(const widechar *print, int count, print_piece word) {
	int has_stop = word.next < count && print[word.next] == '.';
	int is_followed = has_stop && word.next + 1 < count && is_print_letter(print[word.next + 1]);
	int first = word.i;
	if (has_stop && !is_followed && is_print_capital(print[word.i]) && word.i > 1 && print[word.i - 1] == '.' && is_print_letter(print[word.i - 2])) return 1;
	while (first > 1 && print[first - 1] == '.' && is_print_letter(print[first - 2]) && (first == 2 || !is_print_letter(print[first - 3]))) first -= 2;
	if (first == word.i && !is_followed) return 0;
	return first == 0 || begins_quotation(print, first) || is_print_hyphen(print[first - 1]) || print[first - 1] == '/';
}

/* The length in print of a dash at `i`, or 0 for none. */
static int dash_length(const widechar *print, int i, int count);

/* Both letters of a range such as "A–Z." have a letter sign (EBAE II
   §12a(4)). A full stop had made the last one look like an initial.
   Two of the same letter, as in "I—I", can be a stammer. */
static int
is_range_letter(const widechar *print, int i, int count) {
	int left = i > 0 && is_print_dash(print[i - 1]) ? i - (print[i - 1] == '-' ? 3 : 2) : i;
	int dash = dash_length(print, left + 1, count);
	int right = left + 1 + dash;
	/* The s in "ABC's—I" belongs to the word before the dash. */
	if (left > 1 && is_apostrophe(print[left - 1]) && is_print_letter(print[left - 2])) return 0;
	return left >= 0 && dash && right < count && (left == i || right == i) &&
			is_print_letter(print[left]) && is_print_letter(print[right]) && !is_same_letter(print[left], print[right]) &&
			(left == 0 || !is_word_character(print[left - 1])) && (right + 1 == count || !is_word_character(print[right + 1]));
}

/*
 * Whether the letter `word` ends the paragraph as a letter, "Vitamin C.": it follows a word, and the full stop after it,
 * maybe with closing marks, is the sentence's and no abbreviation's. "I" is a word there, "so am I.", and V, X, and L
 * are numerals far more often, "CHAPTER V.", which have no letter sign (Rule VII.30).
 */
static int
is_last_letter(const widechar *print, int count, print_piece word) {
	int end = word.next + 1;
	if (word.next >= count || print[word.next] != '.' || word.i < 2 || !is_print_blank(print[word.i - 1]) || !is_print_letter(print[word.i - 2])) return 0;
	if (print[word.i] == 'I' || print[word.i] == 'V' || print[word.i] == 'X' || print[word.i] == 'L') return 0;
	while (end < count && !is_word_character(print[end]) && !is_print_blank(print[end])) end++;
	return end == count;
}

/*
 * How the letter sign of `word` is put right: 1 where it has one, -1 where it has none,
 * and 0 where it stays as liblouis writes it, as after a Greek letter: "When Latin letters
 * of such abbreviations immediately follow the non-Latin letter(s), insert a letter sign
 * before the first Latin letter" (Rule VIII.31.c), "µg/mL", which reads "mg/mL" without.
 * - A letter with 's has one (`is_letter_with_s`), and one that an apostrophe leaves
 *   others out beside has none, "rock 'n' roll", "D'Artagnan", and "l'orange": "The letter
 *   sign is not required when the letter is preceded and/or followed by the apostrophe,
 *   indicating omission of letters" (Rule II.12.b(4); British 4.1.1).
 * - In British braille one of the letters of "a.m." and "B.B.C." has none, for it "has an
 *   abbreviation point" (5.6.2), but liblouis gives most of them one. A letter with a stop
 *   and a space after it keeps its sign, as at the end of a sentence, "to see J." (5.6.3).
 * - Beside a slash and another letter it has none in American braille, "c/o" (Rule
 *   II.12.b(1); the manual, 12.1d(3)), and one in British, "I/O" ⠰⠠⠊⠸⠌⠰⠠⠕ (5.6.2).
 * - "Letters of the alphabet ... joined by a hyphen" have one, "a-j" ⠰⠁⠤⠰⠚, and one joined
 *   to a word, or in American braille to a number, "b-1" ⠰⠃⠤⠼⠁ (Rule II.12.a(4); British
 *   5.6.7), but liblouis gives a, i, and o none (`is_joined_letter`). So has a single one in
 *   brackets in British braille, "(a)" (5.6.2).
 * - "Do not use the letter indicator before the words a, I, and O" (the manual, 12.1b),
 *   as liblouis does in uncontracted American braille.
 * - A letter that is "not followed by a period indicating an abbreviation" has one in
 *   American braille (Rule II.12.a(2)). Print shows which period it is at a paragraph's end
 *   alone (`is_last_letter`): "Vitamin C." came back as "Vitamin Can."
 */
static int
letter_sign(int rules, const widechar *print, int count, const translation *t, print_piece word, const capital_range *capitals) {
	widechar letter = print[word.i];
	widechar before = word.i > 0 ? print[word.i - 1] : ' ';
	widechar after = word.next < count ? print[word.next] : ' ';
	/* "Insert a letter sign before the first Latin letter" after others, "µsec" (Rule VIII.31.c), which liblouis does before some units. */
	if (is_micro(before)) return rules == RULES_AMERICAN && word.start < word.end && t->chars[word.start] != CELL_56;
	/* Keep the letter sign for an accent outside a computer name,
	   even when the next character is an apostrophe (".a_ç's"). */
	if (rules == RULES_AMERICAN && letter > 'z' && word.start >= 2 &&
			spells(t->chars, word.start - 2, word.start, "_:")) return 0;
	if (is_letter_with_s(print, word, capitals)) return 1;
	if (word.next > word.i + 1) return print[word.i + 1] == '\'' ? -1 : 0;
	if (before == '\'' || after == '\'') return -1;
	/* "The letter sign is not required when the letter is followed by the number sign" (Rule II.12.b(2)), and British
	   braille's addresses are in computer braille. */
	if (is_print_digit(after) || (rules == RULES_BRITISH && is_in_address(print, word.i, count))) return 0;
	if (rules == RULES_BRITISH && is_dotted_letter(print, count, word)) return -1;
	/* A lower-case i or o beside a dash is a letter, distinguished
	   from the words "I" and "O" in British braille (5.6.2). */
	if (rules == RULES_BRITISH && (letter == 'i' || letter == 'o') &&
			((is_print_dash(before) && !is_compound_hyphen(print, word.i - 1, count)) ||
			 (is_print_dash(after) && !is_compound_hyphen(print, word.next, count)))) return 1;
	if ((after == '/' && word.next + 1 < count && is_print_letter(print[word.next + 1])) || (before == '/' && word.i > 1 && is_print_letter(print[word.i - 2])))
		return rules == RULES_BRITISH ? 1 : -1;
	if (rules == RULES_AMERICAN && is_last_letter(print, count, word)) return 1;
	if (rules == RULES_AMERICAN && is_range_letter(print, word.i, count)) return 1;
	if (letter > 'z' || strchr("AIOaio", (char)letter) == NULL) return 0;
	if (is_compound_hyphen(print, word.next, count) || is_compound_hyphen(print, word.i - 1, count)) {
		if (rules == RULES_AMERICAN && word.next + 1 < count && is_print_digit(print[word.next + 1])) return 1;
		if (is_joined_to_word_sign(print, count, t, word)) return 0;
		return is_joined_letter(print, count, word) ? 1 : -((letter | 0x20) == 'a' && begins_quotation(print, word.i));
	}
	if (rules == RULES_BRITISH) return (before == '(' && after == ')') || (before == '[' && after == ']');
	return (letter == 'a' || is_print_capital(letter)) && begins_quotation(print, word.i) ? -1 : 0;
}

/*
 * Where the letters of `word` begin that would be a word beside its last apostrophe in contracted braille, or -1. A letter
 * sign tells them from it (Rule II.12; British 5.6.1): the letters of a shortform after the apostrophe, "ha'af" ⠓⠁⠄⠰⠁⠋
 * and "Ba'al", which came back as "ha'after" and "Ba'also" (Rule II.12.a(3); British 8.7.5), and the letter of a familiar
 * word before its ending, "y'll" ⠰⠽⠄⠇⠇, which came back as "you'll" (Rule XI.36.b; British 8.2.3). American braille does not
 * require the sign beside an apostrophe (Rule II.12.b(4)), but nothing else tells these cells from the word (B334).
 */
static int
letters_like_a_word(const widechar *print, print_piece word) {
	/* The shortforms of letters alone in Rule XVI and British 3.6, but "ll", which is the ending 'll here. */
	static const char shortforms[] = " ab abv ac acr af afn afw ag alm alr al alt alw bl brl cd dcv dcvg dcl dclg ei fr gd grt hm hmf imm xs xf lr"
			" myf nec nei pd qk rcv rcvg rjc rjcg sd td tgr tm tn wd yr yrf yrvs ";
	int last = word.next;
	while (last > word.i && !is_apostrophe(print[last - 1])) last--;
	if (last > word.i && is_listed(print, last, word.next, shortforms)) return last;
	return last == word.i + 2 && is_listed(print, word.i, word.i + 1, " c p s t w x y ") && is_listed(print, last, word.next, " d ll re t ve ") ? word.i : -1;
}

/* Writes the word `print[start..end)`, which has a sign of one cell, to `out` in letters, with the contractions they have. */
static void
put_spelled_word(const widechar *print, int start, int end, cell_list *out) {
	static const char *const spelled[][2] = {
			{" you ", "y\\"}, {" out ", "\\t"}, {" this ", "?is"}, {" that ", "?at"}, {" which ", ":i*"}, {" shall ", "%all"}, {" child ", "*ild"},
			{" still ", "/ill"}, {" just ", "ju/"}, {" rather ", "ra!r"}, {" very ", "v]y"}, {" every ", "\"ey"}, {" knowledge ", "\"kl$ge"},
			{" were ", "w]e"}, {" enough ", "5\\<"},
	};
	for (size_t k = 0; k < sizeof spelled / sizeof spelled[0]; k++) {
		if (is_listed(print, start, end, spelled[k][0])) {
			put_letters(out, spelled[k][1]);
			return;
		}
	}
	for (int k = start; k < end; k++) put_cell(out, letter_cell((char)(print[k] | 0x20)));
}

/*
 * Writes `word` to `out` with letters in place of a word sign that stands after an apostrophe, "d'you" ⠙⠄⠽⠳ and
 * "cur'us", or before one, "do'" and "you's": "One-cell whole-word contractions may be used when followed by the apostrophe
 * only in the familiar word combinations", "it's" and its like, and "should not be used after the apostrophe, nor in rare or
 * colloquial forms" (Rule XI.36.b). British braille has them before 'd, 'll, 're, 's, 't, and 've (8.2.3). Returns 0, with
 * nothing written, for any other word, and for "o'clock", whose short form ⠕⠄⠉ is no word sign.
 */
static int
put_word_beside_apostrophe(int rules, const widechar *print, int count, const translation *t, print_piece word, capital_range *capitals, cell_list *out) {
	static const char familiar[] = " can's child's it's people's so's still's that's will's can't that'd that'll it'd it'll you'd you'll you're you've ";
	int first = word.i;
	int last = word.next;
	int sign = word.start;
	int in_capitals = capitals->start <= word.i && word.i < capitals->end;
	int ends_capitals = 0;
	/* A whole word in capitals can have the same contraction,
	   "AS'LL". Leave capitals shared across words to put_capitals. */
	if (in_capitals && (capitals->start != word.i || capitals->end != word.next)) return 0;
	/* The words before the first apostrophe and after the last one. */
	while (first < word.next && !is_apostrophe(print[first])) first++;
	while (last > word.i && !is_apostrophe(print[last - 1])) last--;
	/* British 5.2.2–3 and 5.2.12 allow a terminator before 's.
	   The NLS manual (15.8a) suggests one where it helps the reader.
	   In EBAE, keep "CD's-friend" from reading "CD's-FR" without
	   making a word of an initial or the abbreviation "ch." (13.2c). */
	if (word.next - first == 2 && word.start < word.end &&
			is_in_capitals(t->chars, word.start + (t->chars[word.start] == CELL_56), word.end)) {
		widechar suffix = print[first + 1];
		if (rules == RULES_BRITISH) ends_capitals = suffix == 's';
		else if (suffix == 's' || suffix == 'd') {
			int next = word.next;
			while (next < count && is_print_dash(print[next])) next++;
			ends_capitals = next > word.next && next < count && is_print_letter(print[next]) && (next + 1 == count || print[next + 1] != '.') &&
					!(next + 2 < count && print[next + 2] == '.' && is_listed(print, next, next + 2, " ch "));
		}
	}
	while (sign < word.end && t->chars[sign] == CELL_6) sign++;
	if (first - word.i > 1 && sign < word.end && is_upper_sign(t->chars[sign]) &&
			(first == word.next ? sign + 1 == word.end && first < count && print[first] == '\'' : sign + 1 < word.end && t->chars[sign + 1] == CELL_3)) {
		/* British 8.2.3 leaves rare colloquial forms in letters. "as'll"
		   and "z'll" would otherwise both be ⠵⠄⠇⠇. A letter before 's
		   has its own sign, so "more's" can keep its contraction. */
		if (!ends_capitals && first < word.next) {
			if (is_listed(print, word.i, word.next, familiar)) return 0;
			if (rules == RULES_BRITISH && (is_listed(print, first + 1, word.next, " s ") ||
					(!is_letter_cell(t->chars[sign]) && is_listed(print, first + 1, word.next, " d ll re t ve ")))) return 0;
		}
		if (in_capitals) capitals->sign = out->count;
		put_cells(out, t->chars, word.start, sign);
		put_spelled_word(print, word.i, first, out);
		if (ends_capitals) put_letters(out, ",'");
		if (in_capitals) {
			word.start = sign + 1;
			put_capitals(print, t, word, capitals, -1, out);
		} else put_cells(out, t->chars, sign + 1, word.end);
		return 1;
	}
	/* Mark the lowercase s of "CD's-it" too. end_letter_signs
	   limits the reach of CD's letter sign to the hyphen. */
	if (ends_capitals && word.next < count && is_print_dash(print[word.next]) &&
			t->chars[word.end - 2] == CELL_3 && t->chars[word.end - 1] == letter_cell((char)print[first + 1])) {
		put_cells(out, t->chars, word.start, word.end - 2);
		put_letters(out, ",'");
		put_cells(out, t->chars, word.end - 2, word.end);
		return 1;
	}
	if (in_capitals) return 0;
	sign = word.end - 1;
	if (last == word.i || word.next - last < 2 || is_listed(print, word.i, word.next, " o'clock ") || sign <= word.start || !is_letter_cell(t->chars[sign]) || t->chars[sign - 1] != CELL_3) return 0;
	put_cells(out, t->chars, word.start, sign);
	put_spelled_word(print, last, word.next, out);
	return 1;
}

/*
 * Writes the cells of `word` to `out`, put right where it follows a number
 * (`put_signed_word`) and in `capitals`, which it moves on to its own.
 */
static void
put_word(const table_emphasis *emphasis, const widechar *print, int count, const translation *t, print_piece word, capital_range *capitals, cell_list *out) {
	int rules = emphasis->rules;
	widechar after = cell_after_number(print, word.i, out);
	/* In "his --there" the British table writes both cells of the
	   dash at "his", then one again at the second hyphen. Leave
	   one for that hyphen to avoid "comthere" (4.3.2). */
	if (rules == RULES_BRITISH && word.next < count && is_print_blank(print[word.next]) &&
			dash_length(print, word.next + 1, count) == 2 && word.end >= word.start + 2 &&
			word.end < t->length && spells(t->chars, word.end - 2, word.end + 1, "---")) word.end--;
	/* A number's sign ends at an apostrophe. */
	if (after == CELL_BLANK || (word.next == word.i + 1 && word.i > 0 && print[word.i - 1] == '\'')) {
		int next = word.next + 1;
		int first = out->count;
		int sign;
		int signed_letter;
		find_capitals(rules, print, count, word, capitals);
		sign = letter_sign(rules, print, count, t, word, capitals);
		signed_letter = sign > 0 ? word.i : -1;
		if (sign <= 0 && emphasis->is_written_contracted) signed_letter = letters_like_a_word(print, word);
		if (sign < 0 && word.start < word.end && t->chars[word.start] == CELL_56) word.start++;
		if (!put_word_beside_apostrophe(rules, print, count, t, word, capitals, out))
			put_capitals(print, t, word, capitals, signed_letter, out);
		/* The table may drop a blank on either side of a dash, as
		   in "His --  there" and "www.a.org -- his". A lower word
		   sign touching it can read as punctuation (EBAE XIII §39). */
		if (rules == RULES_AMERICAN && out->count > first && is_lower_word(out->cells, out->count - 1, out->count) &&
				(begins_with(t->chars, word.end, t->length, "--") || (first >= 2 && spells(out->cells, first - 2, first, "--"))) &&
				is_listed(print, word.i, word.next, " be enough were his in was ")) {
			out->count--;
			put_spelled_word(print, word.i, word.next, out);
		}
		/* A whole ⠡ after a dash reads "child" (EBAE XI §36).
		   Write the letters of "ch" there as liblouis does alone.
		   "Ch." keeps its contraction (the manual, 13.2c). */
		if (rules == RULES_AMERICAN && word.i > 0 && is_print_dash(print[word.i - 1]) &&
				(word.next == count || print[word.next] != '.') && is_listed(print, word.i, word.next, " ch ") &&
				out->count > 0 && out->cells[out->count - 1] == letter_cell('*')) {
			out->cells[out->count - 1] = letter_cell('c');
			put_cell(out, letter_cell('h'));
		}
		if (rules == RULES_AMERICAN && word.next == capitals->end && is_compound_hyphen(print, word.next, count) && next < count &&
				is_print_letter(print[next]) && !is_print_capital(print[next]) && holds_capitals(out, capitals)) {
			put_cell(out, CELL_6);
			put_cell(out, CELL_3);
		}
	} else if (!put_signed_word(rules, print, count, t, word, after, out)) {
		put_cells(out, t->chars, word.start, word.end);
	}
}

/*
 * Writes the cells of the pound sign `pound` to `out`, with EBAE's own in
 * place of liblouis's ⠼: ⠇ right before a number, "£25" ⠇⠼⠃⠑ (the manual,
 * 13.1b), and ⠈⠇ alone or beside a word (13.1e), also between letters or
 * digits and a number, "US£5", where ⠇ would be a letter.
 */
static void
put_pound(const widechar *print, const translation *t, print_piece pound, cell_list *out) {
	int is_inside = pound.i > 0 && (is_print_letter(print[pound.i - 1]) || is_print_digit(print[pound.i - 1]));
	/* The ⠼ of a second pound sign is no number's. */
	int is_before_number = pound.end < t->length && t->chars[pound.end] == CELL_3456 && print[pound.next] != POUND_SIGN;
	for (int k = pound.start; k < pound.end; k++) {
		int is_sign = t->chars[k] == CELL_3456;
		if (is_sign && (is_inside || !is_before_number)) put_cell(out, CELL_4);
		put_cell(out, is_sign ? letter_cell('l') : t->chars[k]);
	}
}

/* EBAE's cell for `mark`, one of . , ; : ! ? in print (Rule I); 0 for any other character. */
static widechar
mark_cell(widechar mark) {
	static const char marks[] = ".,;:!?";
	static const widechar cells[] = {CELL_256, CELL_2, CELL_23, CELL_25, CELL_235, CELL_236};
	for (size_t k = 0; k < sizeof cells / sizeof cells[0]; k++)
		if (mark == (widechar)marks[k]) return cells[k];
	return 0;
}

/*
 * Writes the cells of `mark`, a character that is no letter, to `out`: where
 * it is inside a word (`is_inside`) and one of the marks . , ; : ! ?, its own
 * cell. So has a full stop that begins a word in capitals, ".NET" ⠲⠠⠠⠝⠑⠞, for
 * liblouis's ⠨ there is the italic sign, and "dis" never comes before a capital
 * sign. A literal ".cat" or "=it" gets computer braille in `mend_addresses`,
 * since ⠲ before a lowercase letter can mean "dis".
 */
static void
put_mark(const widechar *print, int count, int contracted, int is_inside, const translation *t, print_piece mark, cell_list *out) {
	const widechar *cells = t->chars + mark.start;
	int length = mark.end - mark.start;
	int is_first_stop = print[mark.i] == '.' && mark.next < count && is_print_capital(print[mark.next]) && begins_quotation(print, mark.i);
	widechar cell = length > 0 ? mark_cell(print[mark.i]) : 0;
	/* Use literary punctuation (EBAE I §1) after a bare micro sign.
	   Otherwise µ. loses its stop, and µ? reads as µth. */
	if (cell && mark.i > 0 && is_micro(print[mark.i - 1]) && (mark.next == count || is_print_blank(print[mark.next]))) {
		put_cell(out, cell);
		return;
	}
	if ((!is_inside && !is_first_stop) || mark.next >= count) cell = 0;
	/* "...the ellipsis should be ... punctuated as a word" (Rule I.7), ⠄⠄⠄⠂, not ⠄⠄⠄⠈⠂. */
	if (length == 2 && cells[0] == CELL_4 && mark.i > 0 && (print[mark.i - 1] == ELLIPSIS || (print[mark.i - 1] == '.' && mark.i > 1 && print[mark.i - 2] == ELLIPSIS))) {
		put_cell(out, cells[1]);
		return;
	}
	/* A sign of emphasis among the cells, which has a blank, stays there. */
	if (cell != 0 && is_print_letter(print[mark.next]) && cells[0] != CELL_BLANK && cells[length - 1] != CELL_BLANK) {
		/* The sign of a single letter after the mark comes before it from liblouis: "a,b" ⠁⠰⠠⠃. "a;b" has
		   one ⠰ for both. */
		int is_signed = cells[0] == CELL_56 &&
				(length > 1 || (contracted && cell == CELL_23 && word_end(print, mark.next, count) == mark.next + 1));
		put_cell(out, cell);
		if (is_signed) put_cell(out, CELL_56);
	} else if (cell == CELL_256 && mark.i > 0 && is_print_letter(print[mark.i - 1]) && length == 2 && cells[0] == CELL_3456 && cells[1] == CELL_46) {
		put_cell(out, cell);
		put_cell(out, CELL_3456);
	} else {
		put_cells(out, cells, 0, length);
	}
}

/*
 * Whether the "a" at `print[i]`, no letter right after it, is the word:
 * nothing but marks follow it before the next blank, dash, or ellipsis. It is
 * none in "a.m.", "a's", "a-b", "a/c", "a(n)", and "a5".
 */
static int
is_word_a(const widechar *print, int i, int count) {
	for (int k = i + 1; k < count; k++) {
		widechar c = print[k];
		int is_double = k + 1 < count && print[k + 1] == c && (c == '-' || c == '.');
		if (is_print_blank(c) || is_double || (c >= 0x2012 && c <= 0x2015) || c == 0x2026) return 1;
		/* `put_level` writes cells. */
		if (is_print_letter(c) || is_print_digit(c) || is_print_hyphen(c) || c == '/' || c == '&' || c == '+' || (c & CELL_BLANK) == CELL_BLANK) return 0;
	}
	return 1;
}

/*
 * Whether two words whose word signs liblouis wrote together, with no cell
 * for the blank at `print[blank]` between them, stand apart by the rules of
 * the comment above; the first word's sign is the cell `sign`.
 */
static int
stand_apart(int rules, const widechar *print, int blank, int count, widechar sign) {
	int next = blank + 1;
	int last = blank - 1;
	/* "to", "into", and "by" are joined to anything but a mark (Rule XIII.41; British 8.4.5). */
	if (!is_word_sign_cell(sign)) return 0;
	while (next < count && is_print_blank(print[next])) next++;
	if (next == count || !is_print_letter(print[next])) return 0;
	if ((print[next] | 0x20) == 'a' && next + 1 < count && !is_print_letter(print[next + 1]) && !is_word_a(print, next, count)) return 1;
	if (rules != RULES_BRITISH) return 0;
	while (last >= 0 && is_print_letter(print[last])) last--;
	return is_compound_hyphen(print, last, count) || is_compound_hyphen(print, word_end(print, next, count), count);
}

/*
 * Writes the cells of `mark`, an apostrophe or a single quotation mark that is
 * settled (`settle_quotes`), to `out`: its own cells in place of those that
 * liblouis chose, beside any sign of emphasis. The number sign after an
 * apostrophe goes before it; returns 1 when that was the next character's.
 */
static int
put_quote(const widechar *print, const translation *t, print_piece mark, cell_list *out) {
	static const widechar opening[] = {CELL_6, CELL_236};
	static const widechar closing[] = {CELL_356, CELL_3};
	const widechar *cells = t->chars;
	int size = 0;
	int k = mark.start;
	int has_number;
	for (; k < mark.end; k++) {
		if (has_cells(cells, k, mark.end, opening, 2) || has_cells(cells, k, mark.end, closing, 2)) size = 2;
		/* ⠠⠄ ends underlining. */
		else if (cells[k] == CELL_236 || cells[k] == CELL_356 || (cells[k] == CELL_3 && !(k > mark.start && cells[k - 1] == CELL_6))) size = 1;
		if (size > 0) break;
	}
	put_cells(out, cells, mark.start, k);
	if (size == 0) return 0;
	k += size;
	has_number = print[mark.i] == '\'' && k < t->length && cells[k] == CELL_3456;
	if (has_number) put_cell(out, cells[k++]);
	if (print[mark.i] == OPENING_QUOTE) put_cells(out, opening, 0, 2);
	else if (print[mark.i] == CLOSING_QUOTE) put_cells(out, closing, 0, 2);
	else put_cell(out, CELL_3);
	put_cells(out, cells, k, mark.end);
	return k > mark.end;
}

/* MARK: - The ellipsis and fractions in American and British braille */

/*
 * What takes other characters than print's before liblouis translates it, `settle_print`.
 *
 * The ellipsis in American braille: "The ellipsis should be spaced and punctuated as a
 * word", ⠄⠄⠄, also where print has no space ("...life's only sign." is ⠦⠄⠄⠄⠀⠇⠊⠋⠑⠄⠎ in Rule
 * I.7), and is "3 dots or asterisks in print". A fourth dot is a full stop: before the
 * ellipsis where print has it at the end of a word, "career. . . . As" ⠲⠀⠄⠄⠄, and after it
 * where a space is before the first dot, "own . . . . Well" ⠄⠄⠄⠲ (the manual, 15.3a). But
 * dots for "the omission of letters in words" are as many ⠄, unspaced, "d..n" ⠙⠄⠄⠝ (Rule
 * I.7.a). liblouis wrote four dots as two blanks, so that "stopped.... Then" had lost them,
 * and joined three to the words beside them (B219). Eight or more are the leaders of a
 * table of contents, and stay as liblouis writes them. British braille follows "print's
 * spacing" (4.4), as liblouis does.
 *
 * A fraction of one character, "½". In American braille it is ⠼⠁⠌⠃, and after a whole
 * number, spaced in print or not, "joined to the whole number by a hyphen, and the number
 * sign is not repeated", "2½" ⠼⠃⠤⠁⠌⠃ (Rule VII.28.c and d), but it is after the hyphen
 * between two fractions, "½-¾" ⠼⠁⠌⠃⠤⠼⠉⠌⠙ (`begins_second_number`). liblouis wrote Nemeth
 * code's ⠹⠂⠌⠆⠼. In British braille it is "written with the numerator and denominator as
 * upper and lower signs", "¼" ⠼⠁⠲ and "2½" ⠼⠃⠼⠁⠆ (6.4.1 and 6.4.2, `put_fraction`), and
 * "the mathematical separation sign (dot 6) should always be used to separate a fraction
 * from following punctuation", as well as a whole number whose mark could be misread as a
 * denominator, "1." ⠼⠁⠠⠲ (6.5.6, `needs_separation`). liblouis knew ¼ and ½ alone, and
 * no such sign.
 */

/* The number that the digits `print[i..)` write, four at most, and in `*end` where they end; -1 for no digit or more. */
static int
number_at(const widechar *print, int i, int count, int *end) {
	int value = 0;
	for (*end = i; *end < count && is_print_digit(print[*end]); (*end)++) {
		if (*end - i == 4) return -1;
		value = 10 * value + (int)(print[*end] - '0');
	}
	return *end > i ? value : -1;
}

/* Whether a typed fraction is at `print[i]`, "1/2" or "15/16", and no date or other row of numbers. */
static int
is_typed_fraction(const widechar *print, int i, int count) {
	int slash, end;
	int top = number_at(print, i, count, &slash);
	int bottom;
	if (top < 1 || slash == count || print[slash] != '/') return 0;
	bottom = number_at(print, slash + 1, count, &end);
	return top < bottom && end - slash <= 3 && (end == count || (print[end] != '/' && !is_print_letter(print[end])));
}

/* Whether the blank `print[i]` is between a whole number and its fraction, "2 ½", or in American braille "2 1/2" too. */
static int
is_blank_in_mixed_number(int rules, const widechar *print, int i, int count) {
	int start = i;
	if (!is_print_blank(print[i]) || i + 1 == count) return 0;
	while (start > 0 && is_print_digit(print[start - 1])) start--;
	if (start == i || (start > 0 && (is_print_letter(print[start - 1]) || strchr(".,/:", (int)(print[start - 1] & 0x7F)) != NULL))) return 0;
	return fraction_of(print[i + 1]) != NULL || (rules == RULES_AMERICAN && is_typed_fraction(print, i + 1, count));
}

/*
 * Where the ellipsis at `print[i]` ends, characters … or dots, side by side or with one
 * blank between each; `i` for none, and for fewer than three dots, more than seven, or,
 * spaced, more than four. `*dots` is how many dots there are, 3 for characters.
 */
static int
ellipsis_end(const widechar *print, int i, int count, int *dots) {
	int is_spaced = i + 2 < count && is_print_blank(print[i + 1]) && print[i + 2] == '.';
	int step = 1 + is_spaced;
	int end = i;
	*dots = 3;
	if (print[i] == ELLIPSIS) {
		while (end < count && print[end] == ELLIPSIS) end++;
		return end;
	}
	while (end < count && print[end] == '.' && (end == i || !is_spaced || is_print_blank(print[end - 1]))) end += step;
	*dots = (end - i) / step;
	return *dots < 3 || *dots > (is_spaced ? 4 : 7) ? i : end - step + 1;
}

/* Whether the dots `print[i..end)` stand for letters left out: after a single letter that is no word, "N.. Y...", or
   inside a word before its last letter, "da..n". */
static int
are_omitted_letters(const widechar *print, int i, int end, int count) {
	if (end - i < 2 || end - i > 7 || i == 0 || !is_print_letter(print[i - 1])) return 0;
	if ((i == 1 || !is_word_character(print[i - 2])) && (print[i - 1] > 'z' || strchr("AIOaio", (char)print[i - 1]) == NULL)) return 1;
	return end < count && is_print_letter(print[end]) && word_end(print, end, count) == end + 1 && strchr("AIOaio", (char)print[end]) == NULL;
}

/* Whether `c` is a typed quotation mark, which may open or close; ` opens and closes code. */
static int
is_typed_quote(widechar c) {
	return c == '"' || c == '\'' || c == '`';
}

/* Whether a quotation mark at `print[i]` opens a quotation, or a bracket, a blank, or a dash is there. */
static int
is_before_word(const widechar *print, int i) {
	return begins_word(print[i]) || (is_typed_quote(print[i]) && begins_quotation(print, i));
}

/* Whether a word or a number begins at `print[i]`, after the marks that open one. */
static int
is_word_at(const widechar *print, int i, int count) {
	while (i < count && (is_opening_mark(print[i]) || is_typed_quote(print[i]) || print[i] == CLOSING_QUOTE)) i++;
	return i < count && is_word_character(print[i]);
}

/*
 * Whether the apostrophe `print[i]` of a British text is given to liblouis as a cell, which parts the letters on either side
 * of it. The tables' rules for "ha'p", "o'd", and "o'l" write the capital sign of their last letter after it, "O'dOwd" (B346), and
 * "be, con and dis may not be contracted before or after the apostrophe" (8.4.17), "O'Connor" (8.10.5).
 */
static int
parts_letters(const widechar *print, int i, int count) {
	int start = i;
	if (print[i] != '\'' || i + 2 >= count) return 0;
	while (start > 0 && is_print_letter(print[start - 1])) start--;
	return is_listed(print, start, i + 2, " ha'p o'd o'l ") || is_listed(print, i + 1, i + 3, " be ") ||
			(i + 3 < count && is_listed(print, i + 1, i + 4, " con dis "));
}

/*
 * What liblouis is given for `print[i]`: a digit for the fraction of a British text, so that
 * the marks and letters after it are written as after a number, and a letter for an ellipsis
 * of an American one, since it is "punctuated as a word", but not after "to", "into", and "by",
 * which are joined to a word and never to a mark (Rule XIII.41.d). `put_fraction` and
 * `put_ellipsis_cells` write their own cells. British text has its ellipses as print has them,
 * and a cell for some of its apostrophes (`parts_letters`).
 * The tables know the Greek letter "µ" as the sign alone.
 */
static widechar
stand_in(int rules, const widechar *print, int i, int count) {
	int end = i;
	int start;
	if (fraction_of(print[i]) != NULL) return '2';
	if (is_micro(print[i])) return MICRO_SIGN;
	if (rules == RULES_BRITISH && parts_letters(print, i, count)) return CELL_3;
	if (rules != RULES_AMERICAN || print[i] != ELLIPSIS || is_in_address(print, i, count)) return print[i];
	while (end > 0 && is_print_blank(print[end - 1])) end--;
	for (start = end; start > 0 && is_print_letter(print[start - 1]); start--) {}
	return is_listed(print, start, end, " to into by ") ? ELLIPSIS : 'x';
}

/* Writes the cells of the ellipsis `piece`, translated as a letter (`stand_in`), in place of that letter's to `out`. */
static void
put_ellipsis_cells(const translation *t, print_piece piece, cell_list *out) {
	for (int k = piece.start; k < piece.end; k++) {
		if (t->chars[k] == letter_cell('x')) put_letters(out, "'''");
		else if (t->chars[k] != CELL_56) put_cell(out, t->chars[k]);
	}
}

/* Print as liblouis is given it (`settle_print`), each character with the bits of `source` of the one it stands for. */
typedef struct {
	widechar *print;
	formtype *typeform;
	const formtype *source;
	int count;
} settled_print;

/* Appends `c` to `out` in place of the print character at `at`. */
static void
put_print(settled_print *out, widechar c, int at) {
	if (out->typeform != NULL) out->typeform[out->count] = out->source[at];
	out->print[out->count++] = c;
}

/* Writes the ellipsis `print[i..end)` of `dots` dots to `out`, with the blanks and the full stop that it has in American braille. */
static void
put_ellipsis(const widechar *print, int i, int end, int count, int dots, settled_print *out) {
	int is_attached = i > 0 && !is_before_word(print, i - 1);
	int is_followed = end < count && is_word_at(print, end, count);
	if (is_attached) {
		if (dots > 3) put_print(out, '.', i);
		put_print(out, ' ', i);
	}
	put_print(out, ELLIPSIS, i);
	if (is_followed) put_print(out, ' ', end - 1);
	else if (dots > 3 && !is_attached) put_print(out, '.', end - 1);
}

/* Whether `c` is a digit or a fraction of one character. */
static int
is_numeral_character(widechar c) {
	return is_print_digit(c) || fraction_of(c) != NULL;
}

/* The length of the dash at `print[i]`, – or — or two hyphens; 0 for none. */
static int
dash_length(const widechar *print, int i, int count) {
	if (i < 0 || i >= count) return 0;
	if (print[i] == 0x2013 || print[i] == 0x2014) return 1;
	return print[i] == '-' && i + 1 < count && print[i + 1] == '-' && (i + 2 == count || print[i + 2] != '-') && (i == 0 || print[i - 1] != '-') ? 2 : 0;
}

/*
 * Whether the blank `print[i]` is beside a dash that has one on either side, inside a sentence, as a small letter after
 * it shows, or a word right before it: "no space is left between a mid-sentence dash and the words that immediately
 * precede and follow it, regardless of print spacing" (the manual, 2.5a; British 4.3.2). liblouis's contracted tables leave
 * the blanks out, but as if they were there, with the signs of words that stand alone: "it – was" ⠭⠤⠤⠴ (Rule XIII.39;
 * the manual, 7.2a). Those round a dash between sentences stay, "We won. — Oh, boy!" (2.5a).
 */
static int
is_blank_beside_dash(const widechar *print, int i, int count) {
	int dash = i + 1;
	int length = dash_length(print, dash, count);
	int next;
	if (!is_print_blank(print[i])) return 0;
	if (length == 0) {
		length = i > 1 && print[i - 1] == '-' ? 2 : 1;
		dash = i - length;
		if (dash_length(print, dash, count) != length) return 0;
	}
	next = dash + length + 1;
	if (dash < 2 || !is_print_blank(print[dash - 1]) || is_print_blank(print[dash - 2]) || next >= count || !is_print_blank(print[next - 1])) return 0;
	/* All between two blanks would be the address. */
	if (is_in_address(print, dash - 2, count) || is_in_address(print, next, count)) return 0;
	return (is_print_letter(print[next]) && !is_print_capital(print[next])) || (is_word_character(print[dash - 2]) && is_word_at(print, next, count));
}

/* Whether `c` of print is a mark that follows a word: a closing bracket, an ellipsis, or one of ".,;:!?". */
static int
is_mark_after_word(widechar c) {
	return c == ELLIPSIS || (c <= '}' && c != '\0' && strchr(".,;:!?)]}", (int)c) != NULL);
}

/*
 * Whether `print[i]` is at the beginning of a word in UEB, "the letters-sequence
 * which follows a space, hyphen or dash and which may be preceded by the
 * punctuation and indicator symbols listed in rule 2.6.2" (Rules of Unified
 * English Braille, 2024, 10.4.3): opening brackets, quotation marks, and
 * apostrophes.
 */
static int
begins_ueb_word(const widechar *print, int i) {
	while (i > 0 && (is_opening_mark(print[i - 1]) || is_apostrophe(print[i - 1]) || print[i - 1] == '"')) i--;
	return i == 0 || is_print_gap(print[i - 1]);
}

/*
 * What the typed " at `print[i]` is given to liblouis as in UEB: “ or ”, which it writes ⠦ and ⠴. They are the signs of
 * every double quotation mark but one with "no way to infer directionality from context" (7.6.1, 7.6.5). liblouis looks for
 * a blank beside a typed one: "But I--" she said" had ⠦ after the dash, a question mark there (7.6.7), and in uncontracted
 * braille ""Yes", he said" had the two cells ⠠⠶. A mark alone, between two letters, or in an address, the inches of 6'2"
 * (3.15), and the marks of code, type="text", stay as they are: ⠦ within a word is a question mark (7.6.7). `open` is 1
 * after a mark that opened a quotation, -1 after one of code, and 0 after one that closed it.
 */
static widechar
directed_quote(const widechar *print, int i, int count, int *open) {
	widechar before = i > 0 ? print[i - 1] : ' ';
	widechar after = i + 1 < count ? print[i + 1] : ' ';
	int may_open = !is_print_blank(after) && (after == '.' || after == ELLIPSIS || !is_mark_after_word(after));
	int may_close = !is_print_blank(before) && (!is_opening_mark(before) || (*open && !may_open));
	int opens;
	if ((!may_open && !may_close) || (is_word_character(before) && is_word_character(after)) || is_in_address(print, i, count)) return '"';
	if (!may_open || !may_close) opens = may_open;
	else if (begins_word(before) && is_word_at(print, i + 1, count)) opens = 1;
	else if (is_word_character(before) || (is_mark_after_word(before) && !is_word_character(after) && !is_apostrophe(after))) opens = 0;
	else opens = !*open;
	if (opens ? !begins_ueb_word(print, i) : *open < 0 || (*open == 0 && is_numeral_character(before))) {
		*open = -opens;
		return '"';
	}
	*open = opens;
	return opens ? 0x201C : CLOSING_DOUBLE_QUOTE;
}

/* The place of the first of the dots right before `print[i]`, two or more or an ellipsis; `i` for none. */
static int
dots_before(const widechar *print, int i) {
	int first = i;
	while (first > 0 && (print[first - 1] == '.' || print[first - 1] == ELLIPSIS)) first--;
	return first + 1 == i && print[first] == '.' ? i : first;
}

/* Whether the typed " at `print[i]`, after dots and right before a word, opens a quotation: the dots begin a word, "..."Well," he
   said", or no mark before them has opened one, "He said..."Well"". liblouis's British tables closed one there. */
static int
opens_after_dots(const widechar *print, int i, int count) {
	int first = dots_before(print, i);
	int marks = 0;
	if (print[i] != '"' || first == i || !is_word_at(print, i, count)) return 0;
	if (first == 0 || begins_word(print[first - 1])) return 1;
	for (int k = 0; k < first; k++) marks += print[k] == '"';
	return marks % 2 == 0;
}

/* Whether the number or the sign of a note is at `print[i]`, in brackets or not: "9", "(9)", "[9]", or "*". */
static int
is_note_at(const widechar *print, int i, int count) {
	if (i < count && (print[i] == '(' || print[i] == '[')) i++;
	return i < count && (is_print_digit(print[i]) || print[i] == '*');
}

/* Whether the typed " at `print[i]` closes a quotation after another mark, "(...)"" and "the end."9", or before a dash after a
   number or a sign, ""5" -- a", where liblouis wrote ⠦, the opening one. */
static int
closes_after_mark(const widechar *print, int i, int count) {
	int next = i + 1;
	int is_after_mark = i > 0 && is_mark_after_word(print[i - 1]);
	if (print[i] != '"' || i == 0 || (is_word_at(print, i, count) && !(is_after_mark && is_note_at(print, next, count)))) return 0;
	if (is_after_mark) return 1;
	while (next < count && (print[next] == ')' || print[next] == ']')) next++;
	if (next < count && is_blank_beside_dash(print, next, count)) next++;
	return dash_length(print, next, count) > 0 && !is_print_blank(print[i - 1]) && !is_opening_mark(print[i - 1]) && !is_typed_quote(print[i - 1]) &&
			dash_length(print, i - 1, count) == 0 && print[i - 1] != '-';
}

/*
 * What the short dash – at `print[i]` is written as. "An unspaced hyphen is substituted for a dash" between "inclusive
 * numbers", "1970–1980" (the manual, 2.6c; British 4.3.1). liblouis's British tables write any other as ⠰⠤, a minus sign,
 * unless it is spaced, so they are given —, which has the dash's cells.
 */
static widechar
settled_short_dash(int rules, const widechar *print, int i, int count) {
	if (i > 0 && i + 1 < count && is_numeral_character(print[i - 1]) && is_numeral_character(print[i + 1])) return '-';
	return rules == RULES_BRITISH ? 0x2014 : print[i];
}

/* Puts the cells of `signs` (`letter_cell`) in `out` in place of the print at `at`: liblouis writes cells in print as they are. */
static void
put_signs(settled_print *out, const char *signs, int at) {
	for (; *signs != '\0'; signs++) put_print(out, letter_cell(*signs), at);
}

/* The most characters looked through for the term in brackets, or the line of arithmetic, that a sign belongs to: a piece
   of text without spaces would take each of its signs through all the others. */
#define LONGEST_TERM 80

/* Whether the bracket that `print[close]` closes holds a term of arithmetic, "(a+b)" and "(2)", and no words or years,
   "(in 1945)", "(p. 12)", and "(1914–1918)": a sign of arithmetic, or numbers of fewer than four digits without a blank, and
   no two letters together. */
static int
closes_term(const widechar *print, int close) {
	int has_sign = 0, has_number = 0, is_reference = 0, digits = 0;
	for (int k = close - 1; k >= 0 && k > close - LONGEST_TERM && print[k] != '('; k--) {
		if (is_print_letter(print[k]) && (is_print_letter(print[k + 1]) || print[k + 1] == '.')) return 0;
		digits = is_print_digit(print[k]) ? digits + 1 : 0;
		has_number = has_number || digits > 0;
		is_reference = is_reference || digits == 4 || is_print_blank(print[k]);
		has_sign = has_sign || print[k] == '+' || print[k] == '=' || print[k] == 0xD7 || print[k] == 0xF7 || print[k] == 0x2212;
	}
	return has_sign || (has_number && !is_reference);
}

/* Whether the digits `print[start..end)` are no base of a power: a year, the end of a range, "12–15", or an amount of money. */
static int
is_year_or_amount(const widechar *print, int start, int end) {
	widechar before = start > 0 ? print[start - 1] : ' ';
	if (before != '.' && before != ',' && end - start == 4) return 1;
	if ((before == '-' || before == 0x2013) && start > 1 && is_print_digit(print[start - 2])) return 1;
	while (start > 0 && (is_print_digit(print[start - 1]) || print[start - 1] == ',' || print[start - 1] == '.')) start--;
	return start > 0 && (print[start - 1] == '$' || print[start - 1] == 0xA3 || print[start - 1] == 0x20AC);
}

/* Whether the one letter `print[at]` is no unit or variable: the plural of a number, "the 1990s", or the numeral of "World War I" and
   "George V", after a word with a capital. */
static int
ends_name_or_decade(const widechar *print, int at) {
	int start = at - 1;
	if (print[at] == 's') return at > 1 && is_print_digit(print[at - 1]) && is_print_digit(print[at - 2]);
	if ((print[at] != 'I' && print[at] != 'V') || at < 3 || !is_print_blank(print[start])) return 0;
	while (start > 0 && is_print_letter(print[start - 1])) start--;
	return at - 1 - start > 1 && is_print_capital(print[start]);
}

/*
 * Whether the raised figures `print[i..end)` are the number of a note, "the end.³", or of several, "¹⁻³", and no index, "10³",
 * "m²", or "¹⁴C": they follow a word or a mark, or a number that is no base (`is_year_or_amount`), or stand before a word.
 * After one letter, a unit, another number, or a term in brackets they are an index, and so is all else that has a sign or a
 * letter, "Fe³⁺".
 */
static int
is_note_number(const widechar *print, int i, int end, int count) {
	int start = i;
	int is_raised;
	int was_digit = 0;
	for (int k = i; k < end; k++) {
		char base = level_base(print[k], &is_raised);
		int is_digit = base >= '0' && base <= '9';
		if (!is_raised || (!is_digit && !(base == '-' && was_digit && k + 1 < end))) return 0;
		was_digit = is_digit;
	}
	if (i == 0 || begins_word(print[i - 1])) return !(end < count && is_print_capital(print[end]) && word_end(print, end, count) <= end + 2);
	if (is_print_digit(print[i - 1])) {
		while (start > 0 && is_print_digit(print[start - 1])) start--;
		return is_year_or_amount(print, start, i);
	}
	if (print[i - 1] == ')' && closes_term(print, i - 1)) return 0;
	while (start > 0 && is_print_letter(print[start - 1])) start--;
	if (i - start == 1) return ends_name_or_decade(print, start);
	if (end > i + 1) return 1;
	/* "in" is inches after a number alone. */
	if (start > 1 && is_print_blank(print[start - 1]) && is_print_digit(print[start - 2]) && is_listed(print, start, i, " in ")) return 0;
	return !is_listed(print, start, i, " mm cm dm km nm ft yd mi mc sec ") && !(i - start == 2 && print[start] == 'C' && print[start + 1] == 'O');
}

/* Puts an asterisk and the number of a note, or two with a hyphen, whose raised figures are `print[i..end)`, in `out`, with the blank before it, and one
   before a word after it. In American braille the marks right after it come before it. Returns the index after what is settled. */
static int
put_note_number(int rules, const widechar *print, int i, int end, int count, settled_print *out) {
	int marks = end;
	int is_raised;
	while (rules == RULES_AMERICAN && marks < count && (print[marks] < 0x80 ? strchr(",.;:!?)]\"'", (int)print[marks]) != NULL : print[marks] == CLOSING_QUOTE || print[marks] == CLOSING_DOUBLE_QUOTE)) marks++;
	for (int k = end; k < marks; k++) put_print(out, print[k], k);
	if (out->count > 0 && !begins_word(out->print[out->count - 1])) put_print(out, ' ', i);
	put_print(out, '*', i);
	for (int k = i; k < end; k++) put_print(out, (widechar)level_base(print[k], &is_raised), k);
	if (marks < count && (is_word_character(print[marks]) || is_opening_mark(print[marks]))) put_print(out, ' ', end - 1);
	return marks;
}

/* Puts the British separation sign ⠠ in `out` where a mark that is a lowered digit too, `print[end]`, follows figures or a sign
   (6.5.3 and 7.5.14); the point of "+.5" is no mark. */
static void
put_separation(const widechar *print, int end, int count, settled_print *out) {
	if (end + 1 < count && print[end] == '.' && is_print_digit(print[end + 1])) return;
	if (end < count && (print[end] < 0x80 ? strchr(",.;:!?)]\"", (int)print[end]) != NULL : print[end] == CLOSING_DOUBLE_QUOTE))
		put_print(out, CELL_6, end - 1);
}

/*
 * Settles the raised or lowered figures that begin at `print[i]`, which liblouis wrote as the codes of characters it lacks
 * (B276), in `out`, and returns the index after them; `i` for none. Their cells go into the print, for liblouis writes
 * those as they are.
 * - UEB has ⠔ before a superscript and ⠢ before a subscript, with ⠰, "H₂O" ⠠⠓⠰⠢⠼⠃⠠⠕ (3.24), and the grouping signs ⠣ and
 *   ⠜ round one that is no single number or letter, "s⁻¹" (11.4.1).
 * - British braille has ⠬ and ⠡, and a whole number "as lower numbers without the numeral sign", "m²" ⠰⠍⠬⠆ (6.5.7), with the
 *   separation sign before a mark that could be another figure (7.5.14).
 * - American braille encloses them in parentheses, "H₂O" ⠠⠓⠶⠼⠃⠶⠠⠕ (the manual, 14.6).
 * In both of these "all print reference markers are represented by the braille asterisk", and "a space is left before and
 * after", but for a note's number right after it, ⠔⠔⠼⠁ (the manual, 17.3; British 7.2.3 to 7.2.5).
 */
static int
put_level(int rules, const widechar *print, int i, int count, settled_print *out) {
	int is_raised, is_other;
	int digits = 0;
	int end = i;
	char base = level_base(print[i], &is_raised);
	if (base == 0) return i;
	for (; end < count && (base = level_base(print[end], &is_other)) != 0 && is_other == is_raised; end++) digits += base >= '0' && base <= '9';
	if (rules != RULES_UEB && is_note_number(print, i, end, count)) return put_note_number(rules, print, i, end, count, out);
	if (rules == RULES_UEB) {
		int is_group = end - i > 1 && digits < end - i;
		put_signs(out, is_group ? ";;" : ";", i);
		put_signs(out, is_raised ? "9" : "5", i);
		if (is_group) put_signs(out, "<", i);
	} else {
		/* "a" is a word, and "aₙ" ⠁⠡⠰⠝ would begin "ach". */
		int is_word_before = rules == RULES_BRITISH && i > 0 && print[i - 1] < 0x80 && strchr("aioAIO", (int)print[i - 1]) != NULL &&
				(i == 1 || begins_word(print[i - 2]));
		if (is_word_before && out->count > 0) {
			widechar letter = out->print[--out->count];
			put_print(out, CELL_56, i - 1);
			put_print(out, letter, i - 1);
		}
		put_signs(out, rules == RULES_AMERICAN ? "7" : is_raised ? "+" : "*", i);
	}
	for (int k = i; k < end; k++) {
		static const char *const ueb[] = {"\"6", "\"-", "\"7", "\"<", "\">"};
		static const char *const american[] = {"@+", "-", ".k"};
		static const char *const british[] = {";6", ";-", ";7"};
		static const char marks[] = "+-=()";
		/* "x⁽ⁿ⁺¹⁾": what shows the index encloses it already. */
		if (rules != RULES_UEB && (print[k] == 0x207D || print[k] == 0x207E || print[k] == 0x208D || print[k] == 0x208E)) continue;
		int is_first = k == i || level_base(print[k - 1], &is_other) < '0' || level_base(print[k - 1], &is_other) > '9';
		base = level_base(print[k], &is_other);
		if (base >= '0' && base <= '9' && rules == RULES_UEB) {
			/* liblouis writes the letters after a digit as after any number: "contractions may not follow a number" (6.5.3). */
			put_print(out, (widechar)base, k);
		} else if (base >= '0' && base <= '9') {
			widechar cell = letter_cell(base == '0' ? 'j' : (char)(base - '1' + 'a'));
			if (is_first && rules != RULES_BRITISH) put_print(out, CELL_3456, k);
			put_print(out, rules == RULES_BRITISH ? lowered(cell) : cell, k);
		} else if (strchr(marks, base) != NULL) {
			put_signs(out, (rules == RULES_UEB ? ueb : rules == RULES_AMERICAN ? american : british)[strchr(marks, base) - marks], k);
		} else {
			if (rules == RULES_BRITISH) put_print(out, CELL_56, k);
			put_print(out, letter_cell(base), k);
		}
	}
	base = level_base(print[end - 1], &is_other);
	if (rules == RULES_UEB && digits < end - i && end - i > 1) put_signs(out, ">", end - 1);
	else if (rules == RULES_AMERICAN) put_signs(out, "7", end - 1);
	else if (rules == RULES_BRITISH && base >= '0' && base <= '9') put_separation(print, end, count, out);
	return end;
}

/* Whether the × at `print[i]` is one of arithmetic, "4 × 6 = 24" and "a 10× lens", and not between two measurements,
   "9 × 12": another sign of arithmetic stands among the numbers beside it, or no number after it. */
static int
is_multiplication(const widechar *print, int i, int count) {
	int next = i + 1;
	while (next < count && is_print_blank(print[next])) next++;
	if (next == count || !is_print_digit(print[next])) return i > 0 && is_print_digit(print[i - 1]);
	for (int step = -1; step <= 1; step += 2)
		for (int k = i + step; k >= 0 && k < count && abs(k - i) < LONGEST_TERM; k += step) {
			int is_raised;
			if (print[k] == '=' || print[k] == 0xF7 || level_base(print[k], &is_raised) != 0) return 1;
			if (!is_print_digit(print[k]) && !is_print_blank(print[k]) && (print[k] > 0xD7 || strchr("+-.,()\xD7", (int)print[k]) == NULL)) break;
		}
	return 0;
}

/* Puts `word`, with a blank on either side where print has none, in `out` in place of the sign at `print[i]`. */
static void
put_word_for_sign(const widechar *print, int i, int count, const char *word, settled_print *out) {
	if (i > 0 && !is_print_blank(print[i - 1])) put_print(out, ' ', i);
	for (; *word != '\0'; word++) put_print(out, (widechar)*word, i);
	if (i + 1 < count && !is_print_blank(print[i + 1])) put_print(out, ' ', i);
}

/* The British sign of arithmetic (`letter_cell`) for `print[i]`, which is in no address; NULL for any other character. */
static const char *
british_sign(const widechar *print, int i, int count) {
	const char *sign = print[i] == '+' ? ";6" : print[i] == '=' ? ";7" : print[i] == 0xD7 ? ";8" : print[i] == 0xF7 ? ";4" : print[i] == 0x2212 ? ";-" : NULL;
	return sign != NULL && !is_in_address(print, i, count) ? sign : NULL;
}

/*
 * Settles the sign at `print[i]` in `out`, and returns 1; 0 for any other character. In American braille § is ⠎⠄ and ¶
 * ⠏⠜ (the manual, 13.1), where liblouis wrote its "ß" and the code of a character it lacks. "The literary braille code
 * uses words to express common mathematical signs", × as "times" and "between measurements" as "by" (14.5), where it
 * wrote ⠡, "child". Print's minus sign, − and no hyphen, had a code too: it is "minus" there, or a hyphen before a
 * number alone, "−5". British braille has signs for them all (2.5), with "a space … before" and none after, "x=5" ⠰⠭ ⠰⠶⠼⠑
 * (6.5.3), but "C++" ⠠⠉⠰⠖⠰⠖; liblouis wrote those between letters as ⠬ and ⠿, "ing" and "for".
 */
static int
put_sign(int rules, const widechar *print, int i, int count, settled_print *out) {
	int is_american = rules == RULES_AMERICAN;
	const char *british = is_american ? NULL : british_sign(print, i, count);
	if (british != NULL) {
		int is_raised;
		int follows = i > 0 && (is_word_character(print[i - 1]) || print[i - 1] == ')' || level_base(print[i - 1], &is_raised) != 0);
		widechar next = i + 1 < count ? print[i + 1] : ' ';
		if (follows && (is_word_character(next) || is_opening_mark(next) || next == '-' || next == 0x2212)) put_print(out, ' ', i);
		put_signs(out, british, i);
		put_separation(print, i + 1, count, out);
		return 1;
	}
	switch (print[i]) {
	case 0xA7:
	case 0xB6:
		if (!is_american) return 0;
		put_signs(out, print[i] == 0xA7 ? "s'" : "p>", i);
		return 1;
	case 0xD7:
		put_word_for_sign(print, i, count, is_multiplication(print, i, count) ? "times" : "by", out);
		return 1;
	case 0x2212:
		if (i > 0 && is_print_digit(print[i - 1 - (i > 1 && is_print_blank(print[i - 1]))])) put_word_for_sign(print, i, count, "minus", out);
		else put_print(out, '-', i);
		return 1;
	default:
		/* The blank after a British sign that has one before it. */
		return !is_american && is_print_blank(print[i]) && i > 0 && british_sign(print, i - 1, count) != NULL &&
				(i == 1 || is_print_blank(print[i - 2]));
	}
}

/* Puts the two letters of "æ" or "œ" at `print[i]` in `out`, and returns 1; 0 for any other character. They "should be written as
   separate letters" (Rule V.25), where liblouis wrote "à", an accent, and "'\x0153'". */
static int
put_ligature(const widechar *print, int i, int count, settled_print *out) {
	widechar small = print[i] == 0xC6 ? 0xE6 : print[i] == 0x152 ? 0x153 : print[i];
	int is_capital = small != print[i];
	int is_in_capitals = is_capital && ((i + 1 < count && is_print_capital(print[i + 1])) || (i > 0 && is_print_capital(print[i - 1])));
	if (small != 0xE6 && small != 0x153) return 0;
	put_print(out, (widechar)((small == 0xE6 ? 'a' : 'o') - (is_capital ? 0x20 : 0)), i);
	put_print(out, is_in_capitals ? 'E' : 'e', i);
	return 1;
}

/*
 * Settles the ellipses, the fractions, the ligatures, the dashes, and the raised and lowered figures of `print[0..count)` in
 * `out`, whose arrays have room for them, as the comments above say. In UEB only the figures and the typed quotation marks
 * are settled.
 */
static void
settle_print(int rules, const widechar *print, int count, settled_print *out) {
	static const widechar hyphens[] = {'-', '-', '-', '-'};
	int is_american = rules == RULES_AMERICAN;
	int typed_dash = is_american ? 4 : 3;
	int open_quotation = 0;
	for (int i = 0; i < count; i++) {
		const char *fraction = is_american ? fraction_of(print[i]) : NULL;
		int is_blank_dropped = is_blank_in_mixed_number(rules, print, i, count);
		int end = put_level(rules, print, i, count, out);
		int dots = 0;
		if (end > i || rules == RULES_UEB) {
			if (end == i) put_print(out, print[i] == '"' ? directed_quote(print, i, count, &open_quotation) : print[i], i);
			else i = end - 1;
			continue;
		}
		if (is_american && (print[i] == '.' || print[i] == ELLIPSIS) && !is_in_address(print, i, count)) {
			for (dots = i; dots < count && print[dots] == '.'; dots++) {}
			if (are_omitted_letters(print, i, dots, count)) {
				for (; i < dots; i++) put_print(out, '\'', i);
				i--;
				continue;
			}
			end = ellipsis_end(print, i, count, &dots);
		}
		if (end > i) {
			put_ellipsis(print, i, end, count, dots, out);
			i = end - 1;
		} else if (is_blank_beside_dash(print, i, count) || put_sign(rules, print, i, count, out)) {
			continue;
		} else if (put_ligature(print, i, count, out)) {
			continue;
		} else if (print[i] == '-' && (i == 0 || print[i - 1] != '-') &&
				has_cells(print, i, count, hyphens, typed_dash) &&
				(i + typed_dash == count || print[i + typed_dash] != '-') && !is_in_address(print, i, count)) {
			/* Four typed hyphens need four cells in American braille
			   (I §5b, §6). British tables leave three for a typed dash
			   "---", so its last cell reads as "com" (4.3.6, 8.4.20). */
			put_print(out, 0x2014, i);
			if (is_american) put_print(out, 0x2014, i + 2);
			i += typed_dash - 1;
		} else if (print[i] == 0x2013) {
			put_print(out, settled_short_dash(rules, print, i, count), i);
		} else if (is_blank_dropped) {
			if (is_american) put_print(out, '-', i);
		} else if (fraction != NULL) {
			if (i > 0 && is_print_digit(print[i - 1])) put_print(out, '-', i);
			for (; *fraction != '\0'; fraction++) put_print(out, (widechar)*fraction, i);
		} else if (opens_after_dots(print, i, count)) {
			put_print(out, 0x201C, i);
		} else if (closes_after_mark(print, i, count)) {
			put_print(out, CLOSING_DOUBLE_QUOTE, i);
		} else {
			put_print(out, print[i], i);
			/* Two dots, or the leaders of a table of contents. */
			while (print[i] == '.' && i + 1 < count && print[i + 1] == '.') put_print(out, '.', ++i);
		}
	}
}

/* The mark inside the number that the digit `print[i]` ends, or with `step` 1 begins: the one before the next digit, as
   the : of "6:15"; 0 for none. */
static widechar
mark_in_number(const widechar *print, int i, int step, int count) {
	while (i >= 0 && i < count && is_print_digit(print[i])) i += step;
	return i > 0 && i + 1 < count && is_print_digit(print[i - 1]) && is_print_digit(print[i + 1]) ? print[i] : 0;
}

/*
 * Whether the digit at `print[i]` begins the second of two numbers that a hyphen joins and
 * one of which has a fraction or a decimal point, "½-¾", "4-4⅜", or "3-4.5", or that are
 * both times, "6:15-7:45": "the number sign must be repeated after the hyphen" (Rule
 * VII.28.c(2), d(2), f(2), and i), which liblouis does not. A whole number's own fraction
 * is none, "2-1/2".
 */
static int
begins_second_number(const widechar *print, int i, int count) {
	widechar before, after;
	int end;
	if (!is_print_digit(print[i]) || !is_compound_hyphen(print, i - 1, count) || i < 2 || !is_print_digit(print[i - 2])) return 0;
	before = mark_in_number(print, i - 2, -1, count);
	after = mark_in_number(print, i, 1, count);
	if (before == '/' || before == '.' || after == '.' || (before == ':' && after == ':')) return 1;
	(void)number_at(print, i, count, &end);
	return is_compound_hyphen(print, end, count) && is_typed_fraction(print, end + 1, count);
}

/* Writes the cells of the character `piece` that is a fraction, translated as a digit, in British braille: "¾" ⠼⠉⠲. */
static void
put_fraction(const widechar *print, const translation *t, print_piece piece, cell_list *out) {
	int is_lowered = 0;
	for (int k = piece.start; k < piece.end; k++) {
		if (t->chars[k] == CELL_3456) continue;
		if (!is_digit_cell(t->chars[k])) {
			put_cell(out, t->chars[k]);
			continue;
		}
		put_cell(out, CELL_3456);
		for (const char *c = fraction_of(print[piece.i]); *c != '\0'; c++) {
			widechar cell = *c == '/' ? 0 : letter_cell(*c == '0' ? 'j' : (char)(*c - '1' + 'a'));
			if (*c == '/') is_lowered = 1;
			else put_cell(out, is_lowered ? lowered(cell) : cell);
		}
	}
}

/*
 * Whether British braille has the separation sign ⠠ between the number before `print[i]` and
 * the mark there, whose cell is `mark`: after a fraction, and after a number that would be a
 * proper fraction with it, "1." and "3?". No letter stands before such a number or after the
 * mark, "A1." and "2.txt".
 */
static int
needs_separation(const widechar *print, int i, int count, widechar mark) {
	if (i == 0 || !is_lowered_digit(mark)) return 0;
	if (fraction_of(print[i - 1]) != NULL) return 1;
	if (i + 1 < count && is_word_character(print[i + 1])) return 0;
	if (!is_print_digit(print[i - 1]) || print[i - 1] == '0' || print[i] > '?' || strchr(",;:.!?", (int)print[i]) == NULL) return 0;
	/* The digits above that number's. */
	for (char digit = (char)('a' + print[i - 1] - '0'); mark != lowered(letter_cell(digit)); digit++)
		if (digit > 'i') return 0;
	return i == 1 || !(is_word_character(print[i - 2]) || print[i - 2] == '.' || print[i - 2] == ',' || is_print_hyphen(print[i - 2]));
}

/* Whether the point `print[i]` begins a number: "When the decimal point precedes the digits, the numeral sign is placed
   before ... the decimal point", ".7" ⠼⠂⠛ (British 6.3.1), where liblouis wrote ⠲⠼⠛, "$7". */
static int
is_leading_point(const widechar *print, int i, int count) {
	return print[i] == '.' && i + 1 < count && is_print_digit(print[i + 1]) && (i == 0 || !(is_word_character(print[i - 1]) || print[i - 1] == '.'));
}

/* MARK: - Web addresses and file names in American and British braille */

/*
 * "For punctuation which is adjacent to, but is not part of, the electronic address or file
 * name, use literary braille punctuation marks. Place such marks outside the Computer Braille
 * Code indicators": "www.a.org." is ⠸⠬ and the address and ⠸⠱⠲ (Appendix C, section 3.j).
 * liblouis's tables write all between two blanks in computer braille, the full stop as ⠨, and
 * typeset quotation marks as ⠦ and ⠴, its 8 and 0 (B219).
 *
 * British braille has computer code of its own between ⠠⠬ and ⠠⠬, "www.a.org/1" ⠠⠬⠺⠺⠺⠲⠁⠲⠕⠗⠛⠌⠡⠠⠬
 * (British Braille, 2.7 and 5.3), where liblouis's tables write the digits and most marks of
 * braille ASCII, whose "1" ⠂ is a comma there.
 */

/* The cells, in braille ASCII, of `mark` beside an address: before it (`opens`), or after it; NULL for what is no such mark. */
static const char *
literary_mark(widechar mark, int opens) {
	switch (mark) {
	case '"': return opens ? "8" : "0";
	case 0x201C: return opens ? "8" : NULL;
	case CLOSING_DOUBLE_QUOTE: return opens ? NULL : "0";
	case OPENING_QUOTE: return opens ? ",8" : NULL;
	case CLOSING_QUOTE: return opens ? NULL : "0'";
	case '(': return opens ? "7" : NULL;
	case '[': return opens ? ",7" : NULL;
	case ')': return opens ? NULL : "7";
	case ']': return opens ? NULL : "7'";
	case '.': return opens ? NULL : "4";
	case ',': return opens ? NULL : "1";
	case ';': return opens ? NULL : "2";
	case ':': return opens ? NULL : "3";
	case '!': return opens ? NULL : "6";
	case '?': return opens ? NULL : "8";
	default: return NULL;
	}
}

/* Whether the last character `print[end - 1]` of the address `print[start..end)` is a mark after it, and no part of it as
   the bracket of "Tea_(meal)" is, nor one of several dots. */
static int
is_mark_after_address(const widechar *print, int start, int end) {
	widechar mark = print[end - 1];
	int brackets = 0;
	if (literary_mark(mark, 0) == NULL || (mark == '.' && print[end - 2] == '.')) return 0;
	if (mark != ')' && mark != ']') return 1;
	for (int k = start; k < end; k++) brackets += (print[k] == (mark == ')' ? '(' : '[')) - (print[k] == mark);
	return brackets < 0;
}

/*
 * Writes `c` of print to `out` in British computer code: a letter after ⠠ where capitals begin and after ⠰ where they end
 * (5.3.4), which `*is_capital` keeps, and a digit or a mark by the list in 2.7. Returns 0, with nothing written, for a
 * character that the code lacks.
 */
static int
put_computer_sign(widechar c, int *is_capital, cell_list *out) {
	static const char characters[] = "1234567890,;:.?!'-\"&[@]+=<>*/)_($%";
	static const char signs[] = "*<%?:$]\\[=12345#'-@&(!)67809/>+^_.";
	/* Those with ⠐ before their sign. The full list includes the caret
	   and grave accent (BAUK, Braille Computer Notation, 2006, table 1E, p. 15). */
	static const char others[] = "|{}\\~#^`";
	static const char second_signs[] = "l()/-;?e";
	const char *place;
	if (c == OPENING_QUOTE || c == CLOSING_QUOTE) c = '\'';
	if (c == 0x201C || c == CLOSING_DOUBLE_QUOTE) c = '"';
	if (c <= ' ' || c > '~') return 0;
	if (is_print_letter(c)) {
		int capital = is_print_capital(c);
		if (capital != *is_capital) put_cell(out, capital ? CELL_6 : CELL_56);
		*is_capital = capital;
		put_cell(out, letter_cell((char)(c | 0x20)));
	} else if ((place = strchr(characters, (int)c)) != NULL) {
		put_cell(out, letter_cell(signs[place - characters]));
	} else if ((place = strchr(others, (int)c)) != NULL) {
		put_cell(out, CELL_5);
		put_cell(out, letter_cell(second_signs[place - others]));
	} else {
		return 0;
	}
	return 1;
}

/*
 * Writes the address `print[start..end)` to `out` between ⠠⠬ and ⠠⠬ in British computer code, each cell with dot 8, by
 * which `mend_cells` knows and keeps it, and then takes it away. Returns 0, with nothing written, where the code lacks a character.
 */
static int
put_british_address(const widechar *print, int start, int end, cell_list *out) {
	int first = out->count;
	int is_capital = 0;
	out->at = start;
	put_cell(out, CELL_6);
	put_cell(out, CELL_346);
	for (int i = start; i < end; i++) {
		out->at = i;
		if (!put_computer_sign(print[i], &is_capital, out)) {
			out->count = first;
			return 0;
		}
	}
	put_cell(out, CELL_6);
	put_cell(out, CELL_346);
	for (int k = first; k < out->count; k++) out->cells[k] |= D8;
	return 1;
}

/*
 * Writes one printable ASCII character in American computer braille
 * (BANA, Computer Braille Code, 2000, §§2.2, 4.2–4.4 and pp. 53–60).
 * A shift changes @ to a grave accent, [ to { and so on. Two capitals
 * take a lock, even with digits or punctuation between them.
 */
static void
put_american_sign(const widechar *print, int i, int end, int *capitals, cell_list *out) {
	widechar c = print[i];
	if (is_print_capital(c)) {
		if (!*capitals) {
			int next = i + 1;
			while (next < end && print[next] <= '~' && !is_print_letter(print[next])) next++;
			*capitals = next < end && print[next] >= 'A' && print[next] <= 'Z';
			put_letters(out, *capitals ? "_>" : "_");
		}
		c |= 0x20;
	} else if (is_print_letter(c) && *capitals) {
		put_letters(out, "_<");
		*capitals = 0;
	} else if (c == '_' || c == '`' || c > 'z') {
		put_cell(out, CELL_456);
		if (c != '_') c -= 0x20;
	}
	put_cell(out, letter_cell((char)c));
}

/*
 * Writes a file or expression like ".cat" or "=it", whose first cells
 * liblouis also gives to italic "cat" or "kit". Keep the whole ASCII name
 * in computer braille (EBAE Appendix C §3), leaving literary marks outside
 * (§3j). Returns its end, or i if there is no such word.
 */
static int
put_literal_word(const widechar *print, int i, int count, cell_list *out) {
	if (i < 0 || i + 1 >= count || (print[i] != '.' && print[i] != '=') ||
			print[i + 1] < 'a' || print[i + 1] > 'z' || !begins_quotation(print, i) ||
			is_compound_hyphen(print, i - 1, count)) return i;
	/* Keep the signs within a name or query, including apostrophes,
	   underscores and single hyphens (§3d). A dash or final mark ends
	   it. Ending at the apostrophe left the s of ".cat's" to mean "so". */
	int end = i + 2;
	for (; end < count && print[end] > ' ' && print[end] <= '~'; end++) {
		widechar c = print[end];
		/* In settled print an ellipsis can be three apostrophes. */
		if (c == '.' || c == '?' || c == '-' || c == '\'') {
			if (end + 1 == count || !is_word_character(print[end + 1])) break;
		} else if (is_opening_mark(c) || literary_mark(c, 0)) break;
	}
	int capitals = 0;
	out->at = i;
	put_letters(out, "_+");
	for (; i < end; i++) {
		out->at = i;
		put_american_sign(print, i, end, &capitals, out);
	}
	put_letters(out, "_:");
	return end;
}

/*
 * Mends addresses in `t`, which liblouis wrote from `print[0..count)` by American or British `rules`.
 * Adds American indicators for literal words that would read as italics, moves the
 * marks beside an American one out of its computer braille, and writes a British one in its own code, as the comment above
 * says; `t->input_pos` goes along. Returns 1, or 0 when memory runs out, leaving `t` empty.
 */
static int
mend_addresses(int rules, const widechar *print, int count, translation *t) {
	const widechar begin[] = {rules == RULES_BRITISH ? CELL_6 : CELL_456, CELL_346};
	const widechar finish[] = {begin[0], rules == RULES_BRITISH ? CELL_346 : CELL_156};
	/* A literal word adds four indicators to its first two characters,
	   then at most two shift or lock cells per character. */
	size_t room = (size_t)t->length + 3 * (size_t)count + 1;
	cell_list out = {malloc(room * sizeof(widechar)), 0, malloc(room * sizeof(int)), 0};
	int k = 0;
	if (out.cells == NULL || out.places == NULL) {
		free(out.cells);
		free(out.places);
		free_translation(t);
		return 0;
	}
	while (k < t->length) {
		int end = k + 2;
		int first = t->input_pos[k];
		int start = first;
		int last = first;
		out.at = t->input_pos[k];
		if (rules == RULES_AMERICAN && t->chars[k] == CELL_46) last = put_literal_word(print, first, count, &out);
		if (last > first) {
			while (k < t->length && t->input_pos[k] < last) k++;
			/* CBC §2.1 has no accented alphabet. Mark a single letter
			   left in literary braille (EBAE II §12a(2)). Without the
			   letter sign the ç of ".aç" reads as cents, ý as yen. */
			if (k < t->length && t->chars[k] == CELL_4 && last < count && is_print_letter(print[last]) &&
					(last + 1 == count || !is_print_letter(print[last + 1]))) {
				out.at = last;
				put_cell(&out, CELL_56);
			}
			/* liblouis can join ".a" to a word sign, or ".to" to any
			   word or number. Restore the missing blank (§3h), except
			   beside a dash, which has its own spacing rules. */
			if (last + 1 < count && is_print_blank(print[last]) && !is_print_dash(print[last + 1]) &&
					k < t->length && t->chars[k] != CELL_BLANK) {
				out.at = last;
				put_cell(&out, CELL_BLANK);
			}
			continue;
		}
		if (!has_cells(t->chars, k, t->length, begin, 2)) {
			put_cell(&out, t->chars[k++]);
			continue;
		}
		while (end < t->length && !has_cells(t->chars, end, t->length, finish, 2)) end++;
		while (last < count && !is_print_blank(print[last])) last++;
		if (rules == RULES_BRITISH) {
			int is_whole = end < t->length && t->input_pos[end] < last && (first == 0 || is_print_blank(print[first - 1]));
			if (is_whole && put_british_address(print, first, last, &out))
				k = end + 2;
			else
				put_cell(&out, t->chars[k++]);
			continue;
		}
		while (start + 1 < last && literary_mark(print[start], 1) != NULL) start++;
		int stop = last;
		while (stop - 1 > start && is_mark_after_address(print, start, stop)) stop--;
		if (end == t->length || t->input_pos[end] >= last) {
			/* No indicator at the end of this word. */
			start = first;
			stop = last;
		}
		for (out.at = first; out.at < start; out.at++) put_letters(&out, literary_mark(print[out.at], 1));
		out.at = start;
		put_cell(&out, CELL_456);
		put_cell(&out, CELL_346);
		for (k += 2; k < end; k++) {
			out.at = t->input_pos[k];
			if (out.at >= start && out.at < stop) put_cell(&out, t->chars[k]);
		}
		if (end == t->length) continue;
		out.at = stop - 1;
		put_cell(&out, CELL_456);
		put_cell(&out, CELL_156);
		for (out.at = stop; out.at < last; out.at++) put_letters(&out, literary_mark(print[out.at], 0));
		k = end + 2;
	}
	free(t->chars);
	free(t->input_pos);
	t->chars = out.cells;
	t->input_pos = out.places;
	t->length = out.count;
	return 1;
}

/* MARK: - Mending American and British braille */

/*
 * Begins the mending of `t` in `out`, with room for `room` cells. Returns 1,
 * or 0 when memory runs out, leaving `t` empty.
 */
static int
begin_mending(cell_list *out, size_t room, translation *t) {
	*out = (cell_list){.cells = malloc(room * sizeof(widechar))};
	if (out->cells == NULL) free_translation(t);
	return out->cells != NULL;
}

/* Gives `t` the cells of `out` in place of its own. */
static void
end_mending(const cell_list *out, translation *t) {
	free(t->chars);
	t->chars = out->cells;
	t->length = out->count;
}

/*
 * In 23 tables @ already has six dots in prose (B349). In an address
 * liblouis selects computer braille (compbrl) and writes @ with dot 7.
 * B316's code for an unknown character doesn't apply. Use the six-dot
 * signs of the code the table chose, American ⠸⠬ … ⠸⠱ or British ⠠⠬ … ⠠⠬
 * (CBC §11.1 and British Braille §5.3). Both cells of each indicator have
 * one place in print, unlike a literal "_:" in an address. Return 0 on
 * allocation failure, leaving t empty.
 */
static int
mend_computer_addresses(const widechar *print, int count, translation *t) {
	cell_list out = {0};
	int copied = 0, next = 0;
	for (int i = 0; i + 1 < t->length; i++) {
		widechar prefix = t->chars[i];
		int british = prefix == CELL_6;
		if ((!british && prefix != CELL_456) || t->chars[i + 1] != CELL_346 || t->input_pos[i] != t->input_pos[i + 1]) continue;
		int start = t->input_pos[i], first = i + 2, stop = first;
		int eight = 0;
		/* Grade 3 can put two words between one pair of indicators,
		   as in "one A-b@c.org". A blank does not end the code. */
		for (; stop + 1 < t->length; stop++) {
			if (t->chars[stop] == prefix && t->chars[stop + 1] == (british ? CELL_346 : CELL_156) &&
					t->input_pos[stop] == t->input_pos[stop + 1]) break;
			if ((t->chars[stop] & OWN_DOTS) && t->chars[stop] != CELL_ESCAPE) eight = 1;
		}
		i = stop;
		if (!eight || stop + 1 >= t->length) continue;
		/* The print spans must be disjoint and fit in the record. */
		if (start < next || t->input_pos[stop] < start || t->input_pos[stop] >= count) continue;
		int end = t->input_pos[stop] + 1;
		/* Keep everything but the failed address, including its indicators
		   and the table's own non-ASCII letters. The longest replacement
		   is a two-cell change of case and one letter. */
		if (!out.cells && !begin_mending(&out, (size_t)t->length + 3 * (size_t)count, t)) return 0;
		put_cells(&out, t->chars, copied, first);
		int capitals = 0;
		for (int at = start, k = first; at < end; at++) {
			int from = k;
			while (k < stop && t->input_pos[k] <= at) k++;
			if (print[at] <= ' ' || print[at] > '~') put_cells(&out, t->chars, from, k);
			else if (!british) put_american_sign(print, at, end, &capitals, &out);
			else if (!put_computer_sign(print[at], &capitals, &out)) put_cells(&out, t->chars, from, k);
		}
		next = end;
		copied = stop;
	}
	if (out.cells) {
		put_cells(&out, t->chars, copied, t->length);
		end_mending(&out, t);
		/* As with spell_unknown_characters, only the old cells had positions. */
		free(t->input_pos);
		t->input_pos = NULL;
	}
	return 1;
}

/* The letters of "com". */
enum { COM_LETTERS = 3 };

/*
 * Writes the letters of "com", which print has at `i`, in place of `length` cells of `t` from `k` on. Returns 1, or 0 when
 * memory runs out, leaving `t` empty.
 */
static int
put_com(int i, int k, int length, translation *t) {
	int rest = t->length - k - length;
	size_t room = (size_t)(k + COM_LETTERS + rest);
	widechar *chars = realloc(t->chars, room * sizeof *chars);
	int *places = realloc(t->input_pos, room * sizeof *places);
	if (chars != NULL) t->chars = chars;
	if (places != NULL) t->input_pos = places;
	if (chars == NULL || places == NULL) {
		free_translation(t);
		return 0;
	}
	memmove(chars + k + COM_LETTERS, chars + k + length, (size_t)rest * sizeof *chars);
	memmove(places + k + COM_LETTERS, places + k + length, (size_t)rest * sizeof *places);
	for (int n = 0; n < COM_LETTERS; n++) {
		chars[k + n] = letter_cell("com"[n]);
		places[k + n] = i + n;
	}
	t->length = (int)room;
	return 1;
}

/*
 * Writes each "com" of the print `print[0..count)` in letters in `t` whose sign touches a hyphen, a dash, or an apostrophe, as the
 * comment above says. Letters that a rule wrote with the mark, "-com", have its place and get their own here, for the passes after
 * this one: the word would begin after them, its sign of italics too, "the book--.comp>atively" (XIII.44), and `mend_stammers`
 * would write them again, "c-comcome". Returns 1, or 0 when memory runs out, leaving `t` empty.
 */
static int
spell_com(const widechar *print, int count, translation *t) {
	const widechar com[COM_LETTERS] = {letter_cell('c'), letter_cell('o'), letter_cell('m')};
	int k = 0;
	for (int i = 1; i + COM_LETTERS <= count; i++) {
		int mark = i - 1;
		int sign;
		int ok = 1;
		if (!is_same_letter(print[i], 'c') || !is_same_letter(print[i + 1], 'o') || !is_same_letter(print[i + 2], 'm')) continue;
		/* A dash's own blanks have no cell. */
		while (mark > 0 && is_print_blank(print[mark])) mark--;
		while (k < t->length && t->input_pos[k] < i) k++;
		if (k == 0 || t->chars[k - 1] == CELL_BLANK || (print[mark] != '\'' && !is_print_dash(print[mark]))) continue;
		for (sign = k; sign < t->length && t->chars[sign] == CELL_6; sign++) {}
		if (sign < t->length && t->chars[sign] == CELL_36 && t->input_pos[sign] < i + COM_LETTERS)
			ok = put_com(i, sign, 1, t);
		else if (k >= COM_LETTERS && has_cells(t->chars, k - COM_LETTERS, k, com, COM_LETTERS))
			ok = put_com(i, k - COM_LETTERS, COM_LETTERS, t);
		else if (sign == k && t->chars[k - 1] == CELL_36 &&
				(k == t->length || t->input_pos[k] >= i + COM_LETTERS || t->chars[k] == com[2]))
			/* The sign is gone, from "mon" of "common" too, whose cells have all the word's place. */
			ok = put_com(i, k, 0, t);
		if (!ok) return 0;
	}
	return 1;
}

/*
 * Mends `t`, which liblouis wrote from the print `print[0..count)` with a
 * table of `emphasis->rules`, not RULES_OTHER, as the comment above says. The
 * places in `t->input_pos` no longer fit then. When requested, record the
 * new first cell of each piece of print for the emphasis signs.
 * Returns 1, or 0 when memory runs out, leaving `t` empty.
 */
static int
mend_cells(const table_emphasis *emphasis, const widechar *print, int count, translation *t, int *starts) {
	int is_american = emphasis->rules == RULES_AMERICAN;
	/* Whether a letter or a digit of the present word (`begins_word`) is written, and whether the cells are in
	   computer braille, where nothing is mended. */
	int is_inside = 0;
	int in_computer = 0;
	/* Room for two cells in place of each of liblouis's, as `put_pound` may
	   write, and, for each character, a letter and two signs: a word of one
	   letter has no more, ⠰ and ⠠. A fraction has four, "⅒" ⠼⠁⠂⠴. */
	cell_list out;
	print_piece piece = {0, 0, 0, 0};
	capital_range capitals = {-1, 0, 0};
	if (!begin_mending(&out, 2 * (size_t)t->length + 4 * (size_t)count, t)) return 0;
	for (; piece.i < count; piece.i = piece.next, piece.start = piece.end) {
		int is_word = is_print_letter(print[piece.i]);
		int written = out.count;
		if (starts != NULL) starts[piece.i] = in_computer ? -1 : written;
		piece.next = is_word ? word_end(print, piece.i, count) : piece.i + 1;
		while (piece.end < t->length && t->input_pos[piece.end] < piece.next) piece.end++;
		if (piece.start < piece.end && !is_american) in_computer = (t->chars[piece.start] & OWN_DOTS) == D8;
		if (piece.start < piece.end && !in_computer) {
			if (is_american && t->chars[piece.start] != CELL_3456 && begins_second_number(print, piece.i, count)) put_cell(&out, CELL_3456);
			if (!is_american && needs_separation(print, piece.i, count, t->chars[piece.start])) put_cell(&out, CELL_6);
		}
		if (piece.start == piece.end && written > 0 && is_print_blank(print[piece.i])) {
			if (stand_apart(emphasis->rules, print, piece.i, count, out.cells[written - 1])) put_cell(&out, CELL_BLANK);
		} else if (in_computer)
			put_cells(&out, t->chars, piece.start, piece.end);
		/* Keep both pairs of cells in a double dash (EBAE I §6).
		   Contracted American braille lost one in "d——d". */
		else if (is_american && dash_length(print, piece.i, count) == 1 &&
				(dash_length(print, piece.i - 1, count) == 1 || dash_length(print, piece.next, count) == 1))
			put_letters(&out, "--");
		else if (!is_american && fraction_of(print[piece.i]) != NULL)
			put_fraction(print, t, piece, &out);
		else if (is_american && print[piece.i] == ELLIPSIS)
			put_ellipsis_cells(t, piece, &out);
		else if (is_word)
			put_word(emphasis, print, count, t, piece, &capitals, &out);
		else if (print[piece.i] == '\'' || print[piece.i] == OPENING_QUOTE || print[piece.i] == CLOSING_QUOTE)
			piece.end += put_quote(print, t, piece, &out);
		else if (!is_american && is_leading_point(print, piece.i, count) && piece.end < t->length && t->chars[piece.end] == CELL_3456) {
			put_cell(&out, t->chars[piece.end++]);
			put_cell(&out, CELL_2);
		} else if (!is_american)
			put_cells(&out, t->chars, piece.start, piece.end);
		else if (print[piece.i] == POUND_SIGN)
			put_pound(print, t, piece, &out);
		else
			put_mark(print, count, emphasis->contracted, is_inside, t, piece, &out);
		/* A sign of computer braille has two cells, which two characters may have brought. */
		if (is_american) touches_computer_braille(out.cells, written > 0 ? written - 1 : 0, out.count, &in_computer);
		is_inside = !begins_word(print[piece.i]) && (is_inside || is_word || is_print_digit(print[piece.i]));
	}
	put_cells(&out, t->chars, piece.start, t->length);
	/* The mark of `put_british_address`. */
	for (int k = 0; k < out.count && !is_american; k++)
		if ((out.cells[k] & OWN_DOTS) == D8) out.cells[k] &= (widechar)~D8;
	end_mending(&out, t);
	return 1;
}

/* MARK: - The apostrophe and the single quotation marks */

/*
 * English print has one character for the apostrophe and the closing single
 * quotation mark, ’, and typed print has ' for the opening one too. Braille has
 * ⠄ for the apostrophe, and marks of their own for quotations: ⠠⠦ and ⠴⠄ in
 * American (Rule I.2 and I.4; the manual, lesson 3) and British braille (4.1 and
 * 4.7), ⠠⠦ and ⠠⠴ in UEB (7.6). liblouis chooses by the cells beside the mark,
 * so that "rock ’n’ roll" was "rock ‘n’ roll" in British braille and UEB (B219).
 *
 * `settle_quotes` tells them apart in the print before it is translated, much as
 * UEB recommends for software: by "a dictionary ... listing the common words
 * beginning or ending with an apostrophe" (7.6.14), and by the letters on either
 * side of the mark (7.6.15). It leaves ' for each apostrophe, ‘ for each opening
 * mark, and ’ for each closing one, which only the mending after liblouis reads.
 */

/* Whether the typed ' at `print[i]`, where a word begins, is that word's apostrophe: "'twas", "'n'", or "'90s". */
static int
begins_with_apostrophe(const widechar *print, int i, int count) {
	int end = i + 1;
	/* A year, and not "'1990", "'10:30", or "'12.5". */
	if (i + 2 < count && is_print_digit(print[i + 1]) && is_print_digit(print[i + 2]))
		return i + 3 == count || !(is_print_digit(print[i + 3]) ||
				(i + 4 < count && is_print_digit(print[i + 4]) && (print[i + 3] == ':' || print[i + 3] == '.' || print[i + 3] == ',')));
	while (end < count && is_print_letter(print[end])) end++;
	return is_listed(print, i + 1, end, " tis twas twere twill twould twixt tisn twasn em n til bout neath cos cuz nuff fraid ");
}

/* Whether the mark at `print[i]`, right after a letter, is likelier an apostrophe than the end of a quotation:
   "dogs'", "goin'", or "o'". */
static int
ends_with_apostrophe(const widechar *print, int i) {
	int start = i;
	while (start > 0 && is_print_letter(print[start - 1])) start--;
	if (i - start > 1 && (print[i - 1] | 0x20) == 's') return 1;
	if (i - start > 3 && (print[i - 2] | 0x20) == 'i' && (print[i - 1] | 0x20) == 'n') return 1;
	return is_listed(print, start, i, " an o th wi ol jus mos tho thro ");
}

/* Whether the typed ' at `print[i]`, where a word begins, opens a quotation that an apostrophe begins, "''Twas so,' he said". */
static int
opens_before_apostrophe(const widechar *print, int i, int count) {
	return print[i] == '\'' && i + 2 < count && is_apostrophe(print[i + 1]) && is_word_character(print[i + 2]) && begins_quotation(print, i);
}

/*
 * The place of the mark that ends the quotation which `print[i]` opened, before
 * the next one opens: the first after a mark, "‘You might ha’ been there,’"; or else
 * the first after a word that has no apostrophe at its end (`ends_with_apostrophe`);
 * or else the last one after a word, when a mark follows it or the quotation is
 * short, "‘old Fireworks’ did it": one that a paragraph leaves open has possessives
 * too, "the horses’ heads". -1 when there is none. Inside another quotation
 * (`is_within`), "‘I knew ‘Boz’ well,’", the one after a mark is the outer one's, when
 * such a word comes before it. A quotation without either has the next one inside it.
 */
static int
closing_quote(const widechar *print, int i, int count, int *is_within) {
	enum { SHORT_WORDS = 4 };
	int after_word = -1;
	int last = -1;
	int words = 1;
	for (int k = i + 1; k < count && print[k] != OPENING_QUOTE && !opens_before_apostrophe(print, k, count); k++) {
		words += is_print_blank(print[k]);
		if (!is_apostrophe(print[k])) continue;
		if (k + 1 < count && is_word_character(print[k + 1])) {
			if (print[k] == '\'' && begins_quotation(print, k) && !begins_with_apostrophe(print, k, count)) break;
			continue;
		}
		if (!is_word_character(print[k - 1])) return *is_within && after_word >= 0 ? after_word : k;
		if (!ends_with_apostrophe(print, k)) {
			if (after_word < 0) after_word = k;
		} else if (words <= SHORT_WORDS || !(k + 2 < count && is_print_blank(print[k + 1]) && is_print_letter(print[k + 2]))) {
			last = k;
		}
	}
	if (after_word >= 0) return after_word;
	*is_within = 1;
	return last;
}

/*
 * Settles what each apostrophe and single quotation mark of the English print
 * `print[0..count)` is, as the comment above says. UEB leaves the typed ones
 * alone, which liblouis writes ⠄ there. A closing mark after another mark stays
 * one with nothing open: its quotation may have begun a paragraph earlier.
 * Those of an address stay, `is_in_address`.
 */
static void
settle_quotes(int rules, widechar *print, int count) {
	/* The mark that ends the quotation that is open, and whether another one is open around it. */
	int end = -1;
	int is_within = 0;
	for (int i = 0; i < count; i++) {
		int is_typed = print[i] == '\'';
		int is_after = i > 0 && is_word_character(print[i - 1]);
		int is_before_dots = i + 1 < count && begins_quotation(print, i) &&
				(print[i + 1] == ELLIPSIS || (print[i + 1] == '.' && i + 2 < count && print[i + 2] == '.'));
		int is_doubled = opens_before_apostrophe(print, i, count);
		int is_before = is_before_dots || is_doubled || (i + 1 < count && is_word_character(print[i + 1]));
		if (print[i] == OPENING_QUOTE) {
			end = closing_quote(print, i, count, &is_within);
		} else if (!is_apostrophe(print[i]) || is_in_address(print, i, count)) {
			continue;
		} else if (i == end) {
			print[i] = CLOSING_QUOTE;
		} else if (is_typed && rules == RULES_UEB) {
			continue;
		} else if (is_after) {
			print[i] = '\'';
		} else if (is_before && begins_quotation(print, i)) {
			int is_opening = is_typed && !begins_with_apostrophe(print, i, count);
			if (is_opening) end = closing_quote(print, i, count, &is_within);
			print[i] = is_opening ? OPENING_QUOTE : '\'';
			/* The second mark is the apostrophe of the word. */
			if (is_doubled) print[++i] = '\'';
		} else if (is_before) {
			/* "a.m.'s" */
			print[i] = '\'';
		} else if (i > 0 && !is_print_blank(print[i - 1]) && print[i - 1] != '\'') {
			print[i] = CLOSING_QUOTE;
			is_within = 0;
		}
	}
}

/* MARK: - Stammered and spelled words in American and British braille */

/*
 * liblouis writes a stammered word with a letter sign and a whole-word sign, "w-will"
 * ⠰⠺⠤⠺, "N-not" ⠰⠠⠝⠤⠝, which says "w-w". The rules have neither (B219): "Stammered
 * words should not be preceded by the letter sign ... Whole-word signs should not be
 * used, and the letter(s) or contraction preceding and following the hyphen in stammered
 * words should be identical" (Rule II.13.a; the manual, 12.5a; British 8.13): "g-go" ⠛⠤⠛⠕,
 * "wh-where" ⠱⠤⠱⠻⠑. Nor has a spelled word a letter sign, "s-t-o-p", nor speech
 * hesitation, "we-e-ek" (Rule II.13.b; British 5.6.11).
 */

/* Whether the `length` letters of print at `j` are those at `i`, in either case. */
static int
has_same_letters(const widechar *print, int i, int j, int length, int count) {
	if (j + length > count) return 0;
	for (int k = 0; k < length; k++)
		if (!is_same_letter(print[i + k], print[j + k])) return 0;
	return 1;
}

/*
 * How many letters the stammer before the word at `print[i]` has, all of which the word
 * begins with: "w-will" 1, "th-these" 2; 0 for none. More than one letter is a stammer
 * only without a vowel, not in "co-conspirator", and only before a word, which has one:
 * in "Sh-sh!" ⠠⠎⠓⠤⠎⠓⠖ the sign ⠩ "must not be used alone", as "shall" (Rule XII.38.d;
 * British 8.3.3). "D-Day" and "S-shaped" are none, nor the numerals "V-VI", nor what goes
 * on after another part, "vitamin-a-and-b".
 */
static int
stammered_letters(const widechar *print, int i, int count) {
	enum { MOST_LETTERS = 3 };
	int start = i - 1;
	int end = i;
	int length;
	if (!is_compound_hyphen(print, i - 1, count)) return 0;
	while (start > 0 && is_print_letter(print[start - 1])) start--;
	while (end < count && is_numeral_letter(print[end])) end++;
	if (end > i + 1 && (end == count || !is_print_letter(print[end]))) return 0;
	length = i - 1 - start;
	if (length > MOST_LETTERS || !has_same_letters(print, start, i, length, count) ||
			(start > 0 && !begins_word(print[start - 1]) && print[start - 1] != '"')) return 0;
	if (is_compound_hyphen(print, start - 1, count)) {
		int before = start - 1 - length;
		if (before < 0 || (before > 0 && !begins_word(print[before - 1]) && print[before - 1] != '"') ||
				!has_same_letters(print, before, start, length, count)) return 0;
	}
	if (length > 1) {
		/* On to the last part, "sh-sh-she", but not over a line of them, which would take long for each. */
		for (int parts = 0; parts < MOST_STAMMERS && is_compound_hyphen(print, i + length, count) &&
				has_same_letters(print, start, i + length + 1, length, count); parts++) i += length + 1;
		if (has_vowel(print, start, start + length, "aeiou") || !has_vowel(print, i, word_end(print, i, count), "aeiouy")) return 0;
	}
	return is_listed(print, i, word_end(print, i, count), " day days shape shaped test tests top tops ") ? 0 : length;
}

/*
 * Whether the letter `print[i]` that hyphens join to others is part of a stammered or a
 * spelled word, "s-s-super", "we-e-ek", or "s-t-o-p", and no letter that means a letter,
 * as in "a-j". "S-s-s" alone keeps its letter signs, for it would be "so-so-so", but not "I-I".
 */
static int
is_spoken_letter(const widechar *print, int i, int count) {
	enum { REACH = 64 };
	int start = i;
	int end = i + 1;
	int parts = 1;
	int has_word = 0;
	int has_other = 0;
	while (start > 0 && i - start < REACH && (is_print_letter(print[start - 1]) || is_compound_hyphen(print, start - 1, count))) start--;
	while (end < count && end - i < REACH && (is_print_letter(print[end]) || is_compound_hyphen(print, end, count))) end++;
	for (int k = start; k < end; k++) {
		int is_letter = is_print_letter(print[k]);
		parts += !is_letter;
		has_word = has_word || (is_letter && k > start && is_print_letter(print[k - 1]));
		has_other = has_other || (is_letter && !is_same_letter(print[k], print[i]));
	}
	if (!has_other) return parts > 1 && print[i] == 'I';
	if (!has_word) return parts > 2;
	if (end > i + 2 && stammered_letters(print, i + 2, count) == 1) return 1;
	/* Drawn out: after the same letter, and before it or after another one alone, "we-e-ek" and "br-r-r", not "Option-N". */
	return i > start + 1 && is_same_letter(print[i - 2], print[i]) &&
			((end > i + 2 && is_same_letter(print[i + 2], print[i])) || i == start + 2 || print[i - 3] == '-');
}

/*
 * Whether the word that ends before `print[i]` is drawn out, "so-o-o": its last letter is spoken again after the hyphen
 * there. Its whole-word sign, with the letters that then have no letter sign, ⠎⠤⠕⠤⠕, would be "s-o-o" (Rule II.13.a).
 */
static int
is_drawn_out(const widechar *print, int i, int count) {
	return is_compound_hyphen(print, i, count) && i + 1 < count && is_same_letter(print[i - 1], print[i + 1]) &&
			(i + 2 == count || !is_print_letter(print[i + 2])) && is_spoken_letter(print, i + 1, count);
}

/* Writes the letters `print[i..i + length)` of a stammer to `out`, "th" and the like in one cell. */
static void
put_stammer(const widechar *print, int i, int length, cell_list *out) {
	for (size_t k = 0; length > 1 && k < DIGRAPH_COUNT; k++) {
		const char *letters = DIGRAPHS[k].letters;
		if (!is_same_letter(print[i], (widechar)letters[0]) || !is_same_letter(print[i + 1], (widechar)letters[1])) continue;
		put_cell(out, letter_cell(DIGRAPHS[k].sign));
		i += 2;
		length -= 2;
		break;
	}
	for (int k = 0; k < length; k++) put_cell(out, letter_cell((char)(print[i + k] | 0x20)));
}

/*
 * Writes the word `word` after its stammer of `length` letters to `out`: those letters, and the rest as `table`
 * writes it inside a word, after an x. Returns 0 when memory runs out.
 */
static int
put_stammered_word(const char *table, const widechar *print, print_piece word, int length, cell_list *out) {
	int rest = word.next - word.i - length;
	int first = 0;
	widechar *inside = malloc(((size_t)rest + 1) * sizeof *inside);
	translation t;
	int ok;
	if (inside == NULL) return 0;
	inside[0] = 'x';
	for (int k = 0; k < rest; k++) {
		widechar c = print[word.i + length + k];
		inside[k + 1] = is_print_capital(c) && c <= 'Z' ? c | 0x20 : c;
	}
	ok = translate(table, 1, inside, NULL, rest + 1, 0, &t);
	free(inside);
	if (!ok) return 0;
	put_stammer(print, word.i, length, out);
	/* Before the x is a letter sign when no more than a letter or a word sign follows it, "of" after "o". */
	while (first < t.length && t.chars[first] != letter_cell('x')) first++;
	for (int k = first + 1; k < t.length; k++) put_cell(out, t.chars[k]);
	free_translation(&t);
	return 1;
}

/*
 * Whether the cells `cells[start..end)` that liblouis wrote for a word after its stammer
 * stand as they are: they begin with the stammer's, `stammer[0..length)`, and are no
 * whole-word sign, nor one with an ending, "can't" ⠉⠄⠞. A shortform may stand, "c-could",
 * and so may letters that "could be confused with" one and have a letter sign, "f-fr" ⠋⠤⠰⠋⠗
 * (Rule II.12.a(3); British 8.7.5).
 */
static int
continues_stammer(const widechar *cells, int start, int end, const widechar *stammer, int length) {
	while (start < end && (cells[start] == CELL_56 || cells[start] == CELL_6)) start++;
	return has_cells(cells, start, end, stammer, length) && start + length < end && cells[start + length] != CELL_3;
}

/* Whether `word` has typed letters and apostrophes alone, and its cells in `t` no sign of underlining, which has a blank. */
static int
is_plain_word(const widechar *print, const translation *t, print_piece word) {
	for (int i = word.i; i < word.next; i++)
		if (print[i] > 'z' || !(is_print_letter(print[i]) || print[i] == '\'')) return 0;
	for (int k = word.start; k < word.end; k++)
		if (t->chars[k] == CELL_BLANK) return 0;
	return word.start < word.end;
}

/*
 * Writes the stammered and the spelled words of `t`, which liblouis wrote from the print
 * `print[0..count)` with `table`, as the comment above says; `t->input_pos` fits after
 * it. Returns 1, or 0 when memory runs out, leaving `t` empty.
 */
static int
mend_stammers(const char *table, int is_contracted, const widechar *print, int count, translation *t) {
	cell_list out;
	print_piece piece = {0, 0, 0, 0};
	/* A word written anew (`is_plain_word`) has two cells at most for a letter, and a blank or a hyphen after it. */
	size_t room = (size_t)t->length + 2 * (size_t)count + 1;
	int ok = 1;
	if (!begin_mending(&out, room, t)) return 0;
	out.places = malloc(room * sizeof *out.places);
	for (; ok && out.places != NULL && piece.i < count; piece.i = piece.next, piece.start = piece.end) {
		int length = 0;
		int is_stammer = 0;
		int is_drawn = 0;
		piece.next = is_print_letter(print[piece.i]) ? word_end(print, piece.i, count) : piece.i + 1;
		while (piece.end < t->length && t->input_pos[piece.end] < piece.next) piece.end++;
		if (is_plain_word(print, t, piece)) {
			int is_letter = piece.next == piece.i + 1;
			int is_spoken = is_letter && is_spoken_letter(print, piece.i, count);
			length = stammered_letters(print, piece.i, count);
			is_stammer = is_spoken == is_letter && piece.next < count && stammered_letters(print, piece.next + 1, count) == piece.next - piece.i;
			is_drawn = !is_letter && is_drawn_out(print, piece.next, count);
			/* The letter sign goes, and a capital sign after it stays, "Bl-blood" ⠠⠃⠇⠤⠃⠇⠕⠕⠙. */
			if ((is_spoken || is_stammer) && t->chars[piece.start] == CELL_56) piece.start++;
		}
		out.at = piece.i;
		if (is_contracted && (is_stammer || is_drawn || length > 0)) {
			cell_list stammer = {.cells = (widechar[3]){0}};
			int stands;
			while (piece.start < piece.end && t->chars[piece.start] == CELL_6) put_cell(&out, t->chars[piece.start++]);
			put_stammer(print, piece.i, is_stammer ? piece.next - piece.i : length, &stammer);
			/* The one cell of a word that is only drawn out is its whole-word sign. */
			stands = length > 0 ? continues_stammer(t->chars, piece.start, piece.end, stammer.cells, stammer.count) : piece.end > piece.start + 1;
			if (is_stammer) {
				for (int k = 0; k < stammer.count; k++) put_cell(&out, stammer.cells[k]);
				piece.start = piece.end;
			} else if (piece.next > piece.i + length && !stands && !is_listed(print, piece.i, piece.next, " hm ")) {
				/* "Hm" keeps its ⠓⠄⠍, for ⠓⠍ is "him" (Rule XVI.47.h). */
				ok = put_stammered_word(table, print, piece, length, &out);
				piece.start = piece.end;
				/* "to" and "into" had no blank after them, and in British braille "IN-" had its hyphen among its cells. */
				if (piece.next < count && (is_print_blank(print[piece.next]) || is_print_hyphen(print[piece.next])) &&
						(piece.end == t->length || t->input_pos[piece.end] > piece.next)) {
					out.at = piece.next;
					put_cell(&out, is_print_blank(print[piece.next]) ? CELL_BLANK : CELL_36);
				}
			}
		}
		for (int k = piece.start; k < piece.end; k++) {
			out.at = t->input_pos[k];
			put_cell(&out, t->chars[k]);
		}
	}
	if (!ok || out.places == NULL) {
		free(out.cells);
		free(out.places);
		free_translation(t);
		return 0;
	}
	for (int k = piece.start; k < t->length; k++) {
		out.at = t->input_pos[k];
		put_cell(&out, t->chars[k]);
	}
	free(t->input_pos);
	t->input_pos = out.places;
	end_mending(&out, t);
	return 1;
}

/* MARK: - Writing UEB */

/* Whether the cell `t->chars[k]` is the ⠄ that liblouis wrote for a closing mark after an s, both of which it takes
   together; not the ⠄ that ends capitals ⠠⠄, or emphasis ⠨⠄, ⠘⠄, or ⠸⠄ (8.6 and 9.4). */
static int
is_closing_dot_3(const widechar *print, int count, const translation *t, int k) {
	int i = t->input_pos[k];
	widechar before = k > 0 ? t->chars[k - 1] : CELL_BLANK;
	return t->chars[k] == CELL_3 && before != CELL_6 && before != CELL_46 && before != CELL_45 && before != CELL_456 && i + 1 < count &&
			(print[i] | 0x20) == 's' && print[i + 1] == CLOSING_QUOTE;
}

/*
 * Mends `t`, which liblouis wrote from the print `print[0..count)` with a table
 * of UEB. "Use the strong groupsign for "ing" ... except at the beginning of a
 * word" (10.4.3, "ingot" ⠔⠛⠕⠞): liblouis uses it there after a bracket, a
 * quotation mark, or an apostrophe, "(ingot)" ⠐⠣⠬⠕⠞⠐⠜ (B219). And it takes each ’
 * after an s for an apostrophe, "‘yes’" ⠠⠦⠽⠑⠎⠄, which `settle_quotes` left for
 * closing marks alone. As in `mend_cells`, the places in `t->input_pos` no
 * longer fit then. Returns 1, or 0 when memory runs out, leaving `t` empty.
 */
static int
mend_ueb_cells(const widechar *print, int count, translation *t) {
	/* What replaces a sign has one cell more than it, for one character or three. */
	cell_list out;
	if (!begin_mending(&out, (size_t)t->length + (size_t)count, t)) return 0;
	for (int k = 0; k < t->length; k++) {
		int i = t->input_pos[k];
		int is_ing = t->chars[k] == CELL_346 && i + 2 < count && (print[i] | 0x20) == 'i' && (print[i + 1] | 0x20) == 'n' &&
				(print[i + 2] | 0x20) == 'g';
		if (is_ing && begins_ueb_word(print, i)) {
			put_cell(&out, CELL_35);
			put_cell(&out, letter_cell('g'));
		} else if (is_closing_dot_3(print, count, t, k)) {
			put_cell(&out, CELL_6);
			put_cell(&out, CELL_356);
		} else {
			put_cell(&out, t->chars[k]);
		}
	}
	end_mending(&out, t);
	return 1;
}

/* Mends `t`, written from `print[0..count)`, by the rules of its table: returns 1, or 0 when memory runs out. */
static int
mend(const char *table, const table_emphasis *emphasis, const widechar *print, int count, translation *t, int *starts) {
	switch (emphasis->rules) {
	case RULES_OTHER: return mend_computer_addresses(print, count, t);
	case RULES_UEB: return mend_ueb_cells(print, count, t);
	default:
		if (!mend_addresses(emphasis->rules, print, count, t) || !spell_com(print, count, t)) return 0;
		return mend_stammers(table, emphasis->is_written_contracted, print, count, t) && mend_cells(emphasis, print, count, t, starts);
	}
}

/* The file name of `table`, which the Mac's helper has by its bare name (main.c), and the iPhone by its path
   (`table_path`). */
static const char *
table_name(const char *table) {
	const char *slash = strrchr(table, '/');
	return slash != NULL ? slash + 1 : table;
}

/*
 * These five tables and their macOS wrappers use computer signs even
 * in prose. `spell_unknown_characters` handles them separately from the
 * addresses in B349. The punctuation lists in World Braille Usage (3rd ed.), Ethiopia,
 * p. 41, Cantonese, p. 171, and Mandarin, p. 196, give no literary @ or ^.
 */
static int
computer_signs(const char *table) {
	const char *name = table_name(table);
	if (strcmp(name, "gez.tbl") == 0 || strcmp(name, "zh-hk.ctb") == 0 || strcmp(name, "zh_HK.tbl") == 0) return SIGNS_ONLY;
	if (strcmp(name, "zh_CHN.tbl") == 0) return SIGNS_MAINLAND;
	if (strcmp(name, "zh-tw.ctb") == 0 || strcmp(name, "zh_TW.tbl") == 0) return SIGNS_TAIWAN;
	if (strcmp(name, "fa-ir-g1.utb") == 0) return SIGNS_PERSIAN;
	return SIGNS_NONE;
}

/* Whether `table` is one of the language `code`, of two letters: "en" for "en-ueb-g1.ctb" and "en_US.tbl". liblouis's
   file names begin with the language, and the table's own comments, which name it too, are out of reach once it is
   loaded. */
static int
is_of_language(const char *table, const char *code) {
	const char *name = table_name(table);
	return strncmp(name, code, 2) == 0 && (name[2] == '-' || name[2] == '_');
}

/* Whether `table` writes English in contracted braille: "the" ⠮. */
static int
writes_contractions(const char *table) {
	static const widechar the[] = {'t', 'h', 'e'};
	translation t;
	int is_sign;
	if (!translate(table, 1, the, NULL, 3, 0, &t)) return 0;
	is_sign = t.length == 1 && t.chars[0] == CELL_THE;
	free_translation(&t);
	return is_sign;
}

/*
 * Whose rules `table` writes print by. UEB is told by the signs it writes
 * (`detect_codes`), which braille of other languages has too, and by its
 * language, and the others by what they write for "1.1-1y": in EBAE one number
 * sign holds over the hyphen, ⠼⠁⠨⠁⠤⠁⠰⠽ (Rule VII.28.a), and in British braille
 * each number has its own, and the point is ⠂, ⠼⠁⠂⠁⠤⠼⠁⠰⠽ (6.1.3 and 6.3). Of the
 * 323 bundled tables and VoiceOver's, only the American and the British ones
 * write either, and Tamil's, which does not read numbers as EBAE does
 * (`signs_numbers`). Welsh, otherwise as British braille is, has no ⠰ before
 * "y", a word.
 */
static int
print_rules(const char *table, const table_emphasis *emphasis) {
	static const widechar print[] = {'1', '.', '1', '-', '1', 'y'};
	static const widechar american[] = {CELL_3456, CELL_A, CELL_46, CELL_A, CELL_36, CELL_A, CELL_56};
	static const widechar british[] = {CELL_3456, CELL_A, CELL_2, CELL_A, CELL_36, CELL_3456, CELL_A, CELL_56};
	int rules = RULES_OTHER;
	translation t;
	if (uses_code(emphasis, CODE_UEB)) return is_of_language(table, "en") ? RULES_UEB : RULES_OTHER;
	if (!translate(table, 1, print, NULL, (int)(sizeof print / sizeof print[0]), 0, &t)) return RULES_OTHER;
	if (emphasis->signs_numbers && has_cells(t.chars, 0, t.length, american, (int)(sizeof american / sizeof american[0])))
		rules = RULES_AMERICAN;
	else if (has_cells(t.chars, 0, t.length, british, (int)(sizeof british / sizeof british[0])))
		rules = RULES_BRITISH;
	free_translation(&t);
	return rules;
}

/* MARK: - Writing American emphasis (DR11) */

/* A whole print word's position among the mended cells, its emphasis,
   and the classes that span the preceding break. Separately marked
   names and titles stay separate even in one line (BANA, English Braille
   American Edition 1994, rev. 2002, II §10b). */
typedef struct {
	int at;
	formtype style, joined;
} ebae_word;

/* Copy up to this word and put its sign before it. II §10e substitutes
   italic for ordinary bold emphasis. For an explicit distinction between
   italic, bold and both, use Braille Formats 2011 §§5.1.4–5, 5.4.3. */
static void
put_ebae_sign(int at, formtype style, int doubled, formtype bold,
		const widechar *cells, int *copied, cell_list *out) {
	put_cells(out, cells, *copied, at);
	*copied = at;
	if ((style & bold) && (style & ~bold)) put_cell(out, CELL_46);
	if (style & bold) put_cell(out, CELL_456);
	put_cell(out, CELL_46);
	if (doubled) put_cell(out, CELL_46);
}

/* Four words or more take a double sign before the first and a single
   before the last. A bold word inside an italic passage keeps the passage
   open (Braille Formats §5.4.3b, Example 5-15). Only the extra class needs
   signs inside, so nesting is at most two levels deep. Where the styles
   change at an endpoint, give the different styles separate runs. */
static void
put_ebae_words(const ebae_word *words, int start, int end, formtype outer,
		formtype bold, const widechar *cells, int *copied, cell_list *out) {
	for (int i = start; i < end; i++) {
		formtype style = words[i].style & ~outer;
		if (!style) continue;
		int last = i;
		for (int j = i + 1; j < end && (words[j].joined & words[j].style & style) == style; j++) {
			if ((words[j].style & ~outer) == style) last = j;
		}
		int passage = last - i >= 3;
		put_ebae_sign(words[i].at, style, passage, bold, cells, copied, out);
		if (passage) {
			put_ebae_words(words, i + 1, last, outer | style, bold, cells, copied, out);
			put_ebae_sign(words[last].at, style, 0, bold, cells, copied, out);
			i = last;
		}
	}
}

/* An apostrophe or single hyphen keeps a word together. A dash, ellipsis
   or slash does not (II §§10a,d and BANA Codes Update 2007 VII §28e(7)).
   Leave a slash between digits inside the number. */
static int
parts_ebae_words(const widechar *print, int i, int count) {
	widechar c = print[i];
	if (c == '/') return i == 0 || i + 1 == count || !is_print_digit(print[i - 1]) || !is_print_digit(print[i + 1]);
	return c == ELLIPSIS || (is_print_gap(c) && !is_compound_hyphen(print, i, count));
}

/* Plan signs on the settled print, then insert at the corresponding mended
   cells. Opening quotes and brackets precede a sign, capitals and numbers
   follow it (II §8). Skip marks alone, isolated letters with a letter sign
   (§10a(2)), and partial words, which require separate uncontracted
   translation (2007 update §11a). Each record is independently styled. */
static void
mark_ebae_words(const widechar *print, const formtype *styles, formtype bold, int count,
		const int *starts, const translation *plain, cell_list *out) {
	ebae_word *words = malloc((size_t)count * sizeof *words);
	int n = 0, copied = 0, previous = -1;
	formtype joined = (formtype)~0;
	if (words == NULL) return;
	for (int i = 0; i < count;) {
		int at;
		formtype style = 0;
		if (parts_ebae_words(print, i, count)) {
			joined &= styles[i];
			i++;
			continue;
		}
		while (i < count && (is_opening_mark(print[i]) || print[i] == '"')) i++;
		if (i == count) break;
		at = starts[i];
		if (at >= 0 && at < plain->length && is_word_character(print[i]) &&
				plain->chars[at] != CELL_56 && plain->chars[at] != CELL_BLANK &&
				!(plain->chars[at] == CELL_456 && at + 1 < plain->length && plain->chars[at + 1] == CELL_346))
			style = styles[i];
		while (i < count && !parts_ebae_words(print, i, count)) {
			if (is_word_character(print[i]) && styles[i] != style) style = 0;
			i++;
		}
		/* Contractions can share a position. Never insert signs out
		   of order or place two on the same cell. */
		if (style != 0) {
			if (at <= previous) {
				free(words);
				return;
			}
			previous = at;
		}
		words[n++] = (ebae_word){at, style, joined};
		joined = (formtype)~0;
	}
	put_ebae_words(words, 0, n, 0, bold, plain->chars, &copied, out);
	put_cells(out, plain->chars, copied, plain->length);
	free(words);
}

/* II §§10a(2),f and Braille Formats 2011 §5.3.8: omit redundant styling
   around a whole quotation. Inner emphasis and words emphasized inside
   unstyled quotation marks still show a distinction. */
static int
is_styled_quotation(const widechar *print, const formtype *styles, int count) {
	if (count < 3 || styles[0] == 0) return 0;
	if (!((print[0] == '"' || print[0] == 0x201C) &&
			(print[count - 1] == '"' || print[count - 1] == CLOSING_DOUBLE_QUOTE))) return 0;
	for (int i = 1; i < count; i++)
		if (styles[i] != styles[0] || (i < count - 1 && (print[i] == '"' || print[i] == CLOSING_DOUBLE_QUOTE))) return 0;
	return 1;
}

/* Compare the actual readings, including contractions and punctuation, of
   the proposed cells and the plain translation against the original print.
   A stray period in ".doc" discards every added sign in this record. */
static void
try_ebae_emphasis(const char *table, const table_emphasis *emphasis, const widechar *print,
		const formtype *styles, int count, const int *starts, translation *plain,
		const widechar *original, int length) {
	translation before = {0}, after = {0};
	formtype bold = ebae_bit(emphasis, TMB_EMPHASIS_BOLD);
	/* Four cells for the longest indicator, a bold italic passage. */
	cell_list marked = {.cells = malloc(((size_t)plain->length + 4 * (size_t)count) * sizeof(widechar))};
	if (marked.cells == NULL) return;
	mark_ebae_words(print, styles, bold, count, starts, plain, &marked);
	if (marked.count > plain->length && marked.count <= MAX_LINE &&
			read_braille(table, emphasis, plain->chars, plain->length, &before) &&
			read_braille(table, emphasis, marked.cells, marked.count, &after) &&
			before.length == after.length && after.length == length &&
			memcmp(original, after.chars, (size_t)length * sizeof(widechar)) == 0 &&
			memcmp(before.chars, after.chars, (size_t)before.length * sizeof(widechar)) == 0) {
		end_mending(&marked, plain);
	} else {
		free(marked.cells);
	}
	free_translation(&before);
	free_translation(&after);
}

/* MARK: - The table, and each record */

/* The probe of `check_readable`: plain lowercase words, which every bundled
   table reads back letter for letter, contracted or not, with punctuation
   where its emphasized words end. */
static const char PROBE[] =
		"alpha bravo, charlie delta echo foxtrot golf hotel. india juliett; kilo lima: mike "
		"november! oscar's papa? quebec";

/*
 * Whether the probe's character at `index` lies in its marked stretches:
 * the passage "delta echo foxtrot golf hotel", five words with the spaces
 * between them, longer than every bundled table's shortest passage (UEB's
 * three words, EBAE's four), and the words "bravo", "juliett", "lima",
 * "november", "oscar", and "papa" alone. The punctuation after each, a
 * comma, a period, a semicolon, a colon, an exclamation mark, a possessive,
 * and a question mark, is not marked: emphasis that ends at punctuation is
 * where EBAE and several of this Mac's tables write signs liblouis reads as
 * punctuation of their own (Thai Grade 2 read "word;" back as "wordbb").
 */
static int
is_probe_marked(size_t index) {
	static const char *marked[] = {
			"bravo", "delta echo foxtrot golf hotel", "juliett", "lima", "november", "oscar", "papa"};
	for (size_t k = 0; k < sizeof marked / sizeof marked[0]; k++) {
		size_t start = (size_t)(strstr(PROBE, marked[k]) - PROBE);
		if (index >= start && index < start + strlen(marked[k])) return 1;
	}
	return 0;
}

/*
 * Marks in `emphasis->readable` each class that liblouis reads back exactly
 * as it writes it with this table, so that `forward` never writes an
 * indicator liblouis would misread. For each class the table has, the probe
 * is translated forward with the class on its marked stretches, then back by
 * liblouis alone, and the class passes when the text comes back as the
 * probe, punctuation included, and the class's bit (and no other carried
 * class's) lies on exactly the marked letters; spaces and punctuation are
 * not looked at for emphasis, since liblouis gives a word's following space
 * its emphasis. `back` reports the readable classes, and the classes the
 * EBAE pass reads (`flags_for_typeform`).
 *
 * liblouis 3.39.0 reads UEB's emphasis back exactly, but not EBAE's italic
 * and bold, or that of most of this Mac's tables that have emphasis rules.
 * EBAE, like ten of this Mac's tables, ends a passage with an indicator
 * BEFORE its last word (`endemphphrase ... before`), as UEB never does:
 * liblouis reads EBAE's italic word indicator (dots 4-6) as a period, its
 * bold one (dots 4-5-6, 4-6) as the end of a bold passage, which drops it,
 * lets a passage run to the end of the paragraph, and writes a stray sign
 * before punctuation that follows a passage, which other braille readers
 * read too. Written, that would change the words of a book TextMouth
 * exported (review E2, October 21, 2026), so the American writer adds
 * those signs after liblouis has written plain cells. liblouis's own EBAE underline
 * passes, and is written and read as liblouis has it. Measured on each run
 * rather than listed by name, so that a table liblouis learns to read passes
 * without a change here, and one of this Mac's tables is judged by what its
 * own rules do.
 */
static void
check_readable(const char *table, table_emphasis *emphasis) {
	size_t length = strlen(PROBE);
	widechar probe[sizeof PROBE];
	formtype marked[sizeof PROBE];
	formtype carried = 0;
	translation braille = {0};
	translation print = {0};
	int plain_reads_back;
	for (size_t i = 0; i < length; i++) probe[i] = (widechar)(unsigned char)PROBE[i];
	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++) carried |= emphasis->bit[i];

	/* The probe must come back as itself when plain, or nothing can be judged. */
	plain_reads_back = translate(table, 1, probe, NULL, (int)length, 0, &braille) &&
			translate(table, 0, braille.chars, NULL, braille.length, 1, &print) &&
			print.length == (int)length && memcmp(print.chars, probe, length * sizeof(widechar)) == 0;
	free_translation(&braille);
	free_translation(&print);
	if (!plain_reads_back) return;

	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++) {
		formtype bit = emphasis->bit[i];
		int passes;
		if (bit == 0) continue;
		for (size_t k = 0; k < length; k++) marked[k] = is_probe_marked(k) ? bit : 0;
		passes = translate(table, 1, probe, marked, (int)length, 0, &braille) &&
				translate(table, 0, braille.chars, NULL, braille.length, 1, &print) &&
				print.length == (int)length && memcmp(print.chars, probe, length * sizeof(widechar)) == 0;
		for (size_t k = 0; passes && k < length; k++)
			if (PROBE[k] >= 'a' && PROBE[k] <= 'z') passes = (print.typeform[k] & carried) == marked[k];
		emphasis->readable[i] = passes;
		free_translation(&braille);
		free_translation(&print);
	}
}

/*
 * Look up the table's sign for a character it doesn't know. A few tables also give
 * individual characters computer braille, even after `add_rules` has supplied the
 * signs of the language's six-dot code. In these alone, spell those characters too.
 * Use the table's own cells for the code, as liblouis does without an `undefined` rule (manual §2.15).
 * For example, the apostrophe is dot 5 in sv-6common.uti and dot 3 in lt-6dot.utb. Return 0 on failure.
 */
static int
look_up_unknown_sign(const char *table, table_emphasis *emphasis) {
	/* A noncharacter. U+FFFF, also a noncharacter, is liblouis's own end of a segment. */
	static const widechar unknown[] = {0xFDD0};
	static const widechar alphabet[] = {
		'\'', '\\', 'x', 'y', 'z', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'
	};
	enum { LETTERS = sizeof alphabet / sizeof alphabet[0] };
	widechar dots[LETTERS];
	translation t;
	if (emphasis->computer_signs) {
		/* The Chinese and Ethiopic tables spell codes in Braille ASCII (even
		   zh_CHN, whose display has no digits). Persian writes the escape
		   itself in eight dots. Use the same six-dot alphabet for the whole
		   escape, as with liblouis's en-us-comp6.ctb. Keeping Persian's raised
		   digits would make 6 and f, hence '\x0026' and '\x002f', identical. */
		for (int i = 0; i < LETTERS; i++) {
			widechar c = alphabet[i];
			emphasis->escape_cells[c] = c == '\\' ? CELL_ESCAPE : letter_cell((char)c);
		}
		return 1;
	}
	if (!translate(table, 1, unknown, NULL, 1, 0, &t)) return 0;
	if (t.length == 1 && (t.chars[0] & OWN_DOTS)) emphasis->unknown_sign = t.chars[0];
	free_translation(&t);
	if (!emphasis->unknown_sign) return 1;
	if (!lou_charToDots(table, alphabet, dots, LETTERS, ucBrl)) return 0;
	for (int i = 0; i < LETTERS; i++) {
		/* A multi-cell backslash has no display cell. liblouis then uses its own escape backslash. */
		if (alphabet[i] == '\\' && dots[i] == CELL_BLANK) dots[i] = CELL_ESCAPE;
		if (dots[i] == CELL_BLANK) return 0;
		emphasis->escape_cells[alphabet[i]] = dots[i];
	}
	return 1;
}

/* An escape's backslash is already written in six dots by the file writers. */
static int
needs_six_dots(const table_emphasis *emphasis, widechar cell) {
	return emphasis->computer_signs ? (cell & OWN_DOTS) != 0 && cell != CELL_ESCAPE : cell == emphasis->unknown_sign;
}

/*
 * Writes the letter `print[at]`, for which a table has eight dots, in six, and returns 1, or 0 when it is no Latin letter.
 * Hong Kong, Iran and Taiwan have the English alphabet for these (World Braille Usage, third edition, pp. 52, 71 and 137),
 * with dot 6 before a capital and twice before a word of them: "Taiwan" and "WHO" in the textbook of the Taipei School for
 * the Visually Impaired (特殊需求領域點字科目教材, p. 129, and p. 158 for files,
 * https://www.tmsb.tp.edu.tw/uploads/1762758468538G9Al9Xpg.pdf), and Iran's manual, pp. 102-103 (`is_persian_letter`).
 * Before a small letter 6-3 ends a run of capitals (the Rules of Unified English Braille, 2024, 8.6.3). Taking dots 7 and 8
 * away doesn't always leave the letter.
 */
static int
put_latin_letter(const widechar *print, int at, int count, cell_list *out) {
	widechar c = print[at];
	widechar before = at > 0 ? print[at - 1] : 0;
	widechar after = at + 1 < count ? print[at + 1] : 0;
	int follows_capital = before >= 'A' && before <= 'Z';
	if (c >= 'a' && c <= 'z') {
		put_cell(out, letter_cell((char)c));
		return 1;
	}
	if (c < 'A' || c > 'Z') return 0;
	if (!follows_capital) {
		put_cell(out, CELL_6);
		if (after >= 'A' && after <= 'Z') put_cell(out, CELL_6);
	}
	put_cell(out, letter_cell((char)(c - 'A' + 'a')));
	if (follows_capital && after >= 'a' && after <= 'z') {
		put_cell(out, CELL_6);
		put_cell(out, CELL_3);
	}
	return 1;
}

/*
 * Writes the code of each unknown character in `t` (`look_up_unknown_sign`), made from `print`: '\x2610' for "☐",
 * '\y1f642' for "🙂", cell for cell as liblouis writes it with a table that has no such sign. No file of TextMouth's holds
 * eight dots, so one emoji failed the export of the whole book. Returns 1, or 0 with `t` empty when a position
 * is invalid or memory runs out.
 */
static int
spell_unknown_characters(const table_emphasis *emphasis, const widechar *print, int count, translation *t) {
	/* '\z0010fffd', the longest code. */
	enum { MOST_CELLS = 12 };
	int unknown = 0;
	cell_list out = {0};
	for (int i = 0; i < t->length; i++) {
		if (!needs_six_dots(emphasis, t->chars[i])) continue;
		/* A code must name the character that made the cell. Never guess a missing position. */
		if (t->input_pos[i] < 0 || t->input_pos[i] >= count) {
			free_translation(t);
			return 0;
		}
		unknown++;
	}
	if (unknown == 0) return 1;
	/* Each code replaces at least one cell. Even after adding the Persian
	   language signs, ((2 * MAX_LINE + 1) * MOST_ROOM + 64) * MOST_CELLS fits in an int. */
	if (!begin_mending(&out, (size_t)t->length + (size_t)unknown * (MOST_CELLS - 1), t)) return 0;
	for (int i = 0, end; i < t->length; i = end) {
		char code[MOST_CELLS + 1];
		unsigned character;
		int at = t->input_pos[i];
		int spell = needs_six_dots(emphasis, t->chars[i]);
		end = i + 1;
		/* Replace a character's entire sign once, including any six-dot cells in it.
		   With an `undefined` sign only, leave the surrounding indicators alone. */
		if (emphasis->computer_signs) {
			while (end < t->length && t->input_pos[end] == at) {
				if (needs_six_dots(emphasis, t->chars[end])) spell = 1;
				end++;
			}
		}
		/* A braille cell in the print is the reader's own. Never mask a genuine eight-dot cell. */
		if (!spell || (emphasis->computer_signs && print[at] >= BRAILLE_FIRST && print[at] <= BRAILLE_LAST)) {
			put_cells(&out, t->chars, i, end);
			continue;
		}
		if (emphasis->computer_signs && put_latin_letter(print, at, count, &out)) continue;
		character = (unsigned)print[at];
		snprintf(code, sizeof code,
				character < 0x10000 ? "'\\x%04x'" : character < 0x100000 ? "'\\y%05x'" : "'\\z%08x'", character);
		for (const char *c = code; *c != '\0'; c++) put_cell(&out, emphasis->escape_cells[(unsigned char)*c]);
	}
	end_mending(&out, t);
	/* The places in the print are those of the cells before. */
	free(t->input_pos);
	t->input_pos = NULL;
	return 1;
}

/*
 * Reads the table's bit for each class of EMPHASIS_CLASSES into `emphasis`,
 * the code it writes each in (`detect_codes`), and which classes liblouis
 * reads back exactly (`check_readable`), the only ones either direction
 * carries.
 */
static void
look_up_emphasis(const char *table, table_emphasis *emphasis) {
	memset(emphasis, 0, sizeof *emphasis);
	for (size_t i = 0; i < EMPHASIS_CLASS_COUNT; i++)
		emphasis->bit[i] = lou_getTypeformForEmphClass(table, EMPHASIS_CLASSES[i].name);
	detect_codes(table, emphasis);
	check_readable(table, emphasis);
	emphasis->signs_numbers = uses_code(emphasis, CODE_EBAE) && reads_signed_numbers(table);
	emphasis->rules = print_rules(table, emphasis);
	emphasis->is_written_contracted = (emphasis->rules == RULES_AMERICAN || emphasis->rules == RULES_BRITISH) && writes_contractions(table);
}

/* Whether `table` writes `mark` in cells of its own, all of six dots. A code such as '\x2010' takes eight cells or more,
   and a table's one sign for all characters that it doesn't know has dot 7 or 8, or is a blank in Italian, French and a few more. */
static int
has_cells_for(const char *table, widechar mark) {
	enum { SHORTEST_CODE = 8 };
	translation t;
	int has = 0;
	int is_sign = 1;
	if (!translate(table, 1, &mark, NULL, 1, 0, &t)) return 0;
	for (int i = 0; i < t.length; i++) {
		has |= t.chars[i] != CELL_BLANK;
		is_sign &= (t.chars[i] & OWN_DOTS) == 0;
	}
	has &= is_sign && t.length < SHORTEST_CODE;
	free_translation(&t);
	return has;
}

/* Looks up what `table` is given for each of TYPESET_MARKS: the mark itself where the table has cells for it, or for none
   of those that could stand in its place. */
static void
look_up_typeset_marks(const char *table, table_emphasis *emphasis) {
	enum { CHOICES = sizeof TYPESET_MARKS[0] / sizeof TYPESET_MARKS[0][0] };
	for (size_t k = 0; k < TYPESET_MARK_COUNT; k++) {
		const widechar *choices = TYPESET_MARKS[k];
		int first = 0;
		emphasis->settled_marks[k] = choices[0];
		/* "3−2" is "3 minus 2" in American braille (`put_sign`). */
		if (choices[0] == 0x2212 && emphasis->rules == RULES_AMERICAN) continue;
		while (first < CHOICES && choices[first] != 0 && !has_cells_for(table, choices[first])) first++;
		if (first < CHOICES && choices[first] != 0) emphasis->settled_marks[k] = choices[first];
	}
}

/*
 * Whether a table with the computer signs `signs` is given the ordinary character, 0xFEE0 before it, for the full-width `c`.
 * Mainland China's has no sign for a full-width letter or digit, and Taiwan's puts a blank after each, inside words and
 * numbers, and after a square bracket. Hong Kong's has signs of its own for them.
 */
static int
is_settled_width(int signs, widechar c) {
	if (signs != SIGNS_MAINLAND && signs != SIGNS_TAIWAN) return 0;
	return (c >= 0xFF10 && c <= 0xFF19) || (c >= 0xFF21 && c <= 0xFF3A) || (c >= 0xFF41 && c <= 0xFF5A) ||
			(signs == SIGNS_TAIWAN && (c == 0xFF3B || c == 0xFF3D));
}

/* Puts in `print` what the table is given for each of TYPESET_MARKS (`look_up_typeset_marks`), and for each full-width
   character (`is_settled_width`). */
static void
settle_typeset_marks(const table_emphasis *emphasis, widechar *print, int count) {
	for (int i = 0; i < count; i++) {
		size_t k = 0;
		/* Nearly all print is below the first of them. */
		if (print[i] < 0xAB) continue;
		if (is_settled_width(emphasis->computer_signs, print[i])) {
			print[i] -= 0xFEE0;
			continue;
		}
		while (k < TYPESET_MARK_COUNT && print[i] != TYPESET_MARKS[k][0]) k++;
		if (k < TYPESET_MARK_COUNT) print[i] = emphasis->settled_marks[k];
	}
}

/*
 * Gives a table of Arabic (`table`) the percent sign, the decimal mark, and the mark of thousands in the
 * shapes it knows. liblouis's have no rule for ٪ ٫ ٬, which print has beside the digits ٠ to ٩, and wrote the
 * code of each, `'\x066a'`. The Unified Arabic Braille of Mada, Qatar: percent ⠒⠏, decimal ⠲, and the comma
 * that is "used to separate long numbers" ⠂, which are what its tables write for % . and , (B172).
 */
static void
settle_arabic_marks(const char *table, widechar *print, int count) {
	if (!is_of_language(table, "ar")) return;
	for (int i = 0; i < count; i++) {
		if (print[i] == 0x66A) print[i] = '%';
		else if (print[i] == 0x66B) print[i] = '.';
		else if (print[i] == 0x66C) print[i] = ',';
	}
}

/*
 * The letters of Persian print, by "the manual" of what follows here: Iran's National Organization for Special Education,
 * مجموعه علائم بریل, 1393 (2014), pp. 32-33 (https://github.com/liblouis/liblouis/issues/2053).
 */
static int
is_persian_letter(widechar c) {
	return (c >= 0x621 && c <= 0x63A) || (c >= 0x641 && c <= 0x64A) ||
			c == 0x67E || c == 0x686 || c == 0x698 || c == 0x6A9 || c == 0x6AF || c == 0x6CC;
}

/*
 * What braille has for the half-space `print[i]` (U+200C) between two pieces of a Persian word, for which there is no sign:
 * nothing, which is 0, or a blank. `out` ends with the print before it. The manual joins the pieces (میروم, کتابها, آسانتر,
 * pp. 53-62), but parts them after a silent heh (خانه ها, خنده دار, pp. 58 and 61), before alef, though not before آ
 * (بی انتها, می افتد, pp. 53 and 60), where equal letters meet in a compound (هم معنی, p. 59), and after a closing quotation
 * mark (p. 62). A heh after alef is spoken, and so are those of گروه (p. 62) and کوه
 * (https://sites.la.utexas.edu/persian_online_resources/phonology/silent-letters-silent-and-consonantal/).
 */
static widechar
persian_half_space(const settled_print *out, const widechar *print, int i, int count) {
	enum { ALEF = 0x627, TEH = 0x62A, REH = 0x631, HEH = 0x647, WAW = 0x648, KEHEH = 0x6A9 };
	widechar after = i + 1 < count ? print[i + 1] : ' ';
	/* The three characters before it, the nearest first. */
	widechar before[3];
	for (int k = 0; k < 3; k++) before[k] = k < out->count ? out->print[out->count - 1 - k] : ' ';
	if (is_print_gap(before[0]) || is_opening_mark(before[0]) || !is_persian_letter(after)) return 0;
	if (after == ALEF || !is_persian_letter(before[0])) return ' ';
	if (before[0] == HEH) return before[1] == ALEF || (before[1] == WAW && (before[2] == REH || before[2] == KEHEH)) ? 0 : ' ';
	/* The endings تر and ترین are joined to every other letter: درشتتر (p. 54). */
	return before[0] == after && !(after == TEH && i + 2 < count && print[i + 2] == REH) ? ' ' : 0;
}

/* Marks which may enclose a Latin passage in Persian print. */
static int
ends_latin_passage(widechar c) {
	return c == ')' || c == ']' || c == '}' || c == 0xBB || c == CLOSING_DOUBLE_QUOTE || is_apostrophe(c);
}

/*
 * Settles Persian print into `out`. Dots 25 stand at both ends of a Latin word or sentence, which is written without
 * contractions, outside its parentheses or quotation marks (the manual, p. 46): spaces and punctuation between Latin words
 * stay inside one pair. Straight double quotes get the table's guillemets (236 and 356, p. 35).
 */
static void
settle_persian(widechar *print, int count, settled_print *out) {
	int inside = 0;
	for (int i = 0; i < count; i++) {
		if (print[i] != '"') continue;
		inside = !inside && i + 1 < count && begins_quotation(print, i);
		print[i] = inside ? 0xAB : 0xBB;
	}
	for (int i = 0; i < count;) {
		/* Find the first and last letters in a run of Latin text and its
		   possible punctuation. Only adjoining enclosures extend the run. */
		int first = i, end;
		while (first < count && !is_print_letter(print[first])) first++;
		end = first;
		for (int k = first; k < count; k++) {
			widechar c = print[k];
			if (is_print_letter(c)) end = k + 1;
			else if (c > 0x7E && !is_print_gap(c) && !is_opening_mark(c) && !ends_latin_passage(c)) break;
		}
		if (first < count) {
			while (first > i && (is_opening_mark(print[first - 1]) || print[first - 1] == '\'')) first--;
			while (end < count && (ends_latin_passage(print[end]) || is_print_digit(print[end]))) end++;
		}
		while (i < first) {
			widechar c = print[i] == 0x200C ? persian_half_space(out, print, i, count) : print[i];
			if (c != 0) put_print(out, c, i);
			i++;
		}
		if (i == count) break;
		put_print(out, CELL_25, i);
		for (; i < end; i++) put_print(out, print[i], i);
		put_print(out, CELL_25, i - 1);
	}
}

/* The five printed tone marks in Taiwan's Zhuyin, or zero for any other character. */
static widechar
zhuyin_tone(widechar c) {
	if (c == 0x2C9) return CELL_3;
	if (c == 0x2CA) return CELL_2;
	if (c == 0x2C7) return CELL_4;
	if (c == 0x2CB) return CELL_5;
	return c == 0x2D9 ? CELL_A : 0;
}

/* The 37 letters on the Taiwanese chart run from ㄅ to ㄩ. */
static int
is_zhuyin_letter(widechar c) {
	return c >= 0x3105 && c <= 0x3129;
}

/* Most Taiwanese books use characters alone and need no room for phonetic spelling. */
static int
has_zhuyin(const widechar *print, int count) {
	for (int i = 0; i < count; i++)
		if (is_zhuyin_letter(print[i]) || zhuyin_tone(print[i])) return 1;
	return 0;
}

/*
 * Both Taiwan tables distinguish a printed phonetic letter from a character
 * with dots 7 and 8. Use the six-dot alphabet of the Taipei School's
 * 特殊需求領域點字科目教材, appendix 5, pp. 84-85 (URL at put_latin_letter).
 * National Taiwan Library, 國語點字自學手冊, 使用規則 1-3: combined finals,
 * empty final, and the tone after each syllable.
 * https://wwwacc.ntl.edu.tw/fp.asp?ctNode=759&fpage=cp&mp=10&xItem=1871
 * For the omitted first tone and the leading neutral tone in print see
 * https://language.moe.gov.tw/001/Upload/files/site_content/M0001/juyin/html_ch/
 */
static void
settle_zhuyin(const widechar *print, int count, settled_print *out) {
	/* Braille ASCII in Unicode order, ㄅ to ㄙ and ㄚ to ㄩ. */
	static const char letters[] = "opmqdfncklrkjeabighje" "><!5w0%(vuxz:*/\\";
	/* Rows ㄧ ㄨ ㄩ, columns ㄚ ㄛ ㄜ ㄝ ㄞ ㄟ ㄠ ㄡ ㄢ ㄣ ㄤ ㄥ. A space means no pair. */
	static const char pairs[][13] = {")0 +5 [st?.y", "93  7$  ]=_&", "   8    ^4 6"};
	for (int i = 0; i < count;) {
		int neutral = print[i] == 0x2D9 && i + 1 < count && is_zhuyin_letter(print[i + 1]);
		widechar tone;
		if (neutral) i++;
		int first = i;
		if (!is_zhuyin_letter(print[i])) {
			tone = zhuyin_tone(print[i]);
			put_print(out, tone ? tone : print[i], i);
			i++;
			continue;
		}
		if (print[i] < 0x311A) {
			put_print(out, letter_cell(letters[print[i] - 0x3105]), i);
			i++;
		}
		if (i < count && print[i] >= 0x311A && print[i] <= 0x3129) {
			char pair = ' ';
			if (print[i] >= 0x3127 && i + 1 < count && print[i + 1] >= 0x311A && print[i + 1] <= 0x3125)
				pair = pairs[print[i] - 0x3127][print[i + 1] - 0x311A];
			put_print(out, letter_cell(pair == ' ' ? letters[print[i] - 0x3105] : pair), i);
			i += pair == ' ' ? 1 : 2;
		}
		/* A neutral mark belongs to the next syllable, all other tones to this one. */
		tone = i < count && print[i] != 0x2D9 ? zhuyin_tone(print[i]) : 0;
		if (neutral || tone) {
			/* ㄓ ㄔ ㄕ ㄖ ㄗ ㄘ ㄙ with a tone and no vowel take the empty final. */
			if (i == first + 1 && print[first] >= 0x3113 && print[first] < 0x311A) put_print(out, CELL_156, first);
			put_print(out, neutral ? CELL_A : tone, neutral ? first - 1 : i);
			if (!neutral) i++;
		} else if (i > first + 1) {
			/* Supply the first tone for a syllable. A lone letter can be the letter itself. */
			put_print(out, CELL_3, i - 1);
		}
	}
}

/*
 * el.ctb gives a straight double quote dots 235678 when neither its prepunc (6-236) nor its
 * postpunc (356-3) rule fits. Keep every sign the table settled. For the rest, open a quotation
 * at a word boundary and close an open one, even around a symbol the table doesn't know.
 * As with mend_ueb_cells, the input positions belong to the original cells only.
 */
static int
mend_greek_quotes(const widechar *print, int count, translation *t) {
	const widechar undecided = CELL(D2 | D3 | D5 | D6 | D7 | D8);
	int inside = 0, extra = 0;
	cell_list out;
	/* Only an undecided quote needs a second cell. */
	for (int i = 0; i < t->length; i++) if (t->chars[i] == undecided) extra++;
	if (extra == 0) return 1;
	if (!begin_mending(&out, (size_t)t->length + extra, t)) return 0;
	for (int i = 0; i < t->length; i++) {
		int at = t->input_pos[i];
		widechar cell = t->chars[i];
		if (at >= 0 && at < count && print[at] == '"') {
			if (cell == CELL_236) inside = 1;
			else if (cell == CELL_356) inside = 0;
			else if (cell == undecided) {
				inside = !inside && at + 1 < count && begins_quotation(print, at);
				put_cell(&out, inside ? CELL_6 : CELL_356);
				cell = inside ? CELL_236 : CELL_3;
			}
		}
		put_cell(&out, cell);
	}
	end_mending(&out, t);
	return 1;
}

/*
 * Translate print to braille, settling punctuation and substitutions before
 * liblouis and mending the cells afterwards, then adding American emphasis.
 * Other tables may need codes for characters they don't know. Keep the caller's
 * original American print for the read-back check. Return 0 on failure.
 */
static int
write_braille(const char *table, const table_emphasis *emphasis, widechar *original, formtype *typeform, int length, translation *result) {
	int rules = emphasis->rules;
	int is_settled = rules != RULES_OTHER;
	int persian = emphasis->computer_signs == SIGNS_PERSIAN;
	int zhuyin = emphasis->computer_signs == SIGNS_TAIWAN && has_zhuyin(original, length);
	int has_stand_ins = is_settled && rules != RULES_UEB;
	widechar *print = original, *stand_ins = NULL;
	int count = length;
	settled_print out = {0};
	formtype *styles = NULL;
	int *starts = NULL;
	int ok = 0;
	settle_arabic_marks(table, print, count);
	settle_typeset_marks(emphasis, print, count);
	if (is_settled || persian || zhuyin) {
		/* English can turn one character into eight. Persian adds two signs per
		   Latin passage, at most one passage every other character. Zhuyin adds
		   at most one cell per pair of letters or letter and tone. */
		size_t room = (is_settled ? 8 : 2) * (size_t)count + 1;
		out = (settled_print){malloc(room * sizeof(widechar)), typeform != NULL ? malloc(room * sizeof(formtype)) : NULL, typeform, 0};
		if (out.print == NULL || (typeform != NULL && out.typeform == NULL)) goto done;
		if (persian) settle_persian(print, count, &out);
		else if (zhuyin) settle_zhuyin(print, count, &out);
		else settle_print(rules, print, count, &out);
		print = out.print;
		typeform = out.typeform;
		count = out.count;
		if (is_settled) settle_quotes(rules, print, count);
	}
	if (has_stand_ins) {
		stand_ins = malloc((size_t)count * sizeof(widechar));
		if (stand_ins == NULL) goto done;
		for (int i = 0; i < count; i++) stand_ins[i] = stand_in(rules, print, i, count);
	}
	/* Set aside the two American styles liblouis cannot write reliably.
	   It still handles its own underline and all other readable classes. */
	if (rules == RULES_AMERICAN && typeform != NULL) {
		formtype mask = ebae_bit(emphasis, TMB_EMPHASIS_ITALIC) | ebae_bit(emphasis, TMB_EMPHASIS_BOLD);
		styles = malloc((size_t)count * sizeof *styles);
		starts = malloc((size_t)count * sizeof *starts);
		if (styles == NULL || starts == NULL) goto done;
		for (int i = 0; i < count; i++) {
			styles[i] = typeform[i] & mask;
			typeform[i] &= ~mask;
			starts[i] = -1;
		}
	}
	ok = translate(table, 1, has_stand_ins ? stand_ins : print, typeform, count, 0, result);
	/* Only the original translation has liblouis's positions. Mending English cells can change their count. */
	if (ok && (emphasis->unknown_sign || emphasis->computer_signs))
		ok = spell_unknown_characters(emphasis, print, count, result);
	else if (ok && strcmp(table_name(table), "el.ctb") == 0) ok = mend_greek_quotes(print, count, result);
	else if (ok) ok = mend(table, emphasis, print, count, result, starts);
	if (ok && styles != NULL && !is_styled_quotation(print, styles, count))
		try_ebae_emphasis(table, emphasis, print, styles, count, starts, result, original, length);
done:
	free(out.print);
	free(out.typeform);
	free(styles);
	free(starts);
	free(stand_ins);
	return ok;
}

/* Hungarian capitals are in Latin-1 except for Ő and Ű. */
static widechar
hungarian_lower(widechar c) {
	if (c == 0x150 || c == 0x170) return c + 1;
	return is_print_capital(c) ? c + 32 : c;
}

/* The rounded front vowels ö ő ü ű. */
static int
is_hungarian_rounded_front(widechar c) {
	return c == 0xF6 || c == 0x151 || c == 0xFC || c == 0x171;
}

/*
 * The front ending of a Hungarian word, e or ö for -hez or -höz, zero to
 * leave the table's choice. Follow the last vowel for rounding. Keep the
 * back form for a stem with any back vowel, as in kocsiban. Of stems
 * with only unrounded front vowels, take a final short e or several vowels
 * without é. This leaves ambiguous forms like híd, sír, férfi and derék
 * alone, while covering kertben, könyvhöz and kicsivel.
 * Rebrus and Szigetvári, Diminutives: Exceptions to Harmonic Uniformity,
 * pp. 103-105, https://real.mtak.hu/45643/1/186_568_2_PB_u.pdf
 * For rounding: https://publicatio.bibl.u-szeged.hu/4968/1/Fenyvesi_Hungarian%20in%20the%20USA.pdf p. 288.
 */
static widechar
hungarian_front_ending(const widechar *print, int end) {
	widechar last = 0;
	int vowels = 0, rounded = 0, has_long_e = 0;
	for (int i = end - 1; i >= 0 && is_print_letter(print[i]); i--) {
		widechar c = hungarian_lower(print[i]);
		if (c == 'a' || c == 0xE1 || c == 'o' || c == 0xF3 || c == 'u' || c == 0xFA) return 0;
		if (is_hungarian_rounded_front(c)) rounded = 1;
		else if (c == 0xE9) has_long_e = 1;
		else if (c != 'e' && c != 'i' && c != 0xED) continue;
		if (!last) last = c;
		vowels++;
	}
	if (!rounded && last != 'e' && (vowels < 2 || has_long_e)) return 0;
	return is_hungarian_rounded_front(last) ? 0xF6 : 'e';
}

/*
 * Each of the following endings shares its cells with another (the same
 * seven word endings cited below). liblouis reads the back form every time.
 * Adjust only an expansion: all three letters must come from the same
 * position, at the suffix's first cell. Never respell a literal ending.
 */
static void
choose_hungarian_ending(translation *t, int i, int kept, widechar cell) {
	widechar *ending = t->chars + i;
	widechar first, middle, last, before, vowel;
	int upper;
	if (kept == 0 || !is_print_letter(t->chars[kept - 1]) || i + 3 > t->length ||
			(i + 3 < t->length && is_print_letter(ending[3])) ||
			t->input_pos[i] != t->input_pos[i + 1] || t->input_pos[i] != t->input_pos[i + 2] ||
			t->input_pos[i] == t->input_pos[i - 1]) return;
	first = hungarian_lower(ending[0]);
	middle = hungarian_lower(ending[1]);
	last = hungarian_lower(ending[2]);
	if (first > 'z' || cell != letter_cell((char)first)) return;
	before = hungarian_lower(t->chars[kept - 1]);
	upper = is_print_capital(ending[1]);
	vowel = hungarian_front_ending(t->chars, kept);
	if (!vowel) return;
	if (middle == 'a' && first == 'b' && last == 'n') {
		/* Leave a doubled b or a one-letter stem to the table. */
		if (before == 'b' || kept < 2 || !is_print_letter(t->chars[kept - 2])) return;
		ending[1] = upper ? 'E' : 'e';
	} else if (middle == 'a' && first == 'v' && last == 'l') {
		/* After a consonant -val and -vel have their own assimilation rules. */
		if (before == 'e' || before == 0xE9 || before == 'i' || before == 0xED || is_hungarian_rounded_front(before))
			ending[1] = upper ? 'E' : 'e';
	} else if (middle == 0xF3 && (first == 'b' || first == 'r' || first == 't') && last == 'l') {
		ending[1] = upper ? 0x150 : 0x151; /* -ből, -ről, -től */
	} else if (middle == 'o' && first == 'h' && last == 'z') {
		ending[1] = upper ? vowel - 32 : vowel;
	}
}

/*
 * Hungarian Braille Committee, Magyar nagy rövid írás szabálykönyv, "7 szóvégi rövidítés"
 * (https://liblouis.io/braille-specs/hungarian/): -ban and -ben use b (12), not l (123).
 * Both tables' hu-hu-g2_exceptions.cti read a final l as "-BAN", even in "hal" (B317).
 * Only undo that single-cell expansion. A real "-BAN" has several cells, and the table
 * has already read the l in -bl, -rl and -tl or the word "lesz". Keep each letter's
 * emphasis. The record needs only the print and emphasis after this last use of positions.
 */
static void
mend_hungarian_endings(const widechar *cells, int n, translation *t) {
	static const widechar suffix[] = {'-', 'B', 'A', 'N'};
	int kept = 0;
	if (t->input_pos == NULL) return;
	for (int i = 0; i < t->length; i++) {
		widechar c = t->chars[i];
		int at = t->input_pos[i];
		if (t->typeform != NULL) t->typeform[kept] = t->typeform[i];
		if (c == '-' && at >= 0 && at < n && cells[at] == letter_cell('l') &&
				has_cells(t->chars, i, t->length, suffix, 4) && t->input_pos[i + 1] == at &&
				t->input_pos[i + 2] == at && t->input_pos[i + 3] == at) {
			widechar before = kept > 0 ? t->chars[kept - 1] : 0;
			c = before != hungarian_lower(before) ? 'L' : 'l';
			i += 3;
		} else if (at >= 0 && at < n) {
			choose_hungarian_ending(t, i, kept, cells[at]);
		}
		t->chars[kept] = c;
		kept++;
	}
	t->length = kept;
}

/* In Italian six-dot braille ⠌ ends both "così" and "example.it/".
   Keep a trailing slash in a path or a domain name. A single word
   with no such clue keeps the letter chosen by ITALIAN_WORDS_READ. */
static void
mend_italian_slashes(translation *t) {
	int path = 0, pending = -1;
	for (int i = 0; i < t->length; i++) {
		widechar c = t->chars[i];
		if (is_print_blank(c)) {
			path = 0;
			pending = -1;
			continue;
		}
		/* A slash ending a liblouis escape such as \56/ belongs to the escape. */
		if (c == '\\') {
			while (i + 1 < t->length && is_print_digit(t->chars[i + 1])) i++;
			if (i + 1 < t->length && t->chars[i + 1] == '/') i++;
			continue;
		}
		if (c == '.' && i > 0 && i + 2 < t->length && is_print_letter(t->chars[i - 1]) &&
				is_print_letter(t->chars[i + 1]) && is_print_letter(t->chars[i + 2])) path = 1;
		if (c != '/' && c != 0xEC) continue;
		widechar next = i + 1 < t->length ? t->chars[i + 1] : 0;
		/* In "sì/no" the two ⠌ are a letter and a slash. In "https://" both are slashes. */
		if (!path && i > 0 && is_print_letter(t->chars[i - 1]) && (next == '/' || next == 0xEC)) {
			t->chars[i] = 0xEC;
			t->chars[++i] = '/';
			pending = -1;
			continue;
		}
		/* The older table can read both slashes in "/tmp/" as ì.
		   Wait for the second before deciding about the first. */
		if (pending >= 0) {
			t->chars[pending] = '/';
			path = 1;
			pending = -1;
		}
		if (c == '/' || is_print_digit(next)) path = 1;
		if (path) t->chars[i] = '/';
		else pending = i;
	}
}

/*
 * Translates one record, the text `line[0..bytes)` and its codes
 * `codes[0..code_bytes)`, each as `getline` read it, and writes its record
 * to `output`. A text of more than `max_chars` characters (at most MAX_LINE)
 * is invalid input. Returns the exit status.
 */
static int
translate_record(const char *table, tmb_mode mode, const table_emphasis *emphasis, const char *line,
		size_t bytes, const char *codes, size_t code_bytes, size_t max_chars, FILE *output) {
	int forward = mode == TMB_MODE_FORWARD;
	size_t count = 0;
	widechar *chars;
	translation out;
	formtype *typeform = NULL;
	unsigned char *flags = NULL;
	int translated;
	int status = TMB_EXIT_DONE;
	/* Each line feed ends its line; it is not part of the record. */
	if (bytes > 0 && line[bytes - 1] == '\n') bytes--;
	if (code_bytes > 0 && codes[code_bytes - 1] == '\n') code_bytes--;
	if (bytes > max_chars * 4 || code_bytes > max_chars) return TMB_EXIT_INPUT_INVALID;
	/* Braille holds its emphasis in its cells, so it brings no codes. */
	if (!forward && code_bytes > 0) return TMB_EXIT_INPUT_INVALID;
	/* An empty paragraph translates to an empty record, without liblouis. */
	if (bytes == 0) {
		if (code_bytes > 0) return TMB_EXIT_INPUT_INVALID;
		return fputs("\n\n", output) == EOF ? TMB_EXIT_OUTPUT : TMB_EXIT_DONE;
	}
	chars = malloc(bytes * sizeof(widechar));
	if (chars == NULL) return TMB_EXIT_TRANSLATION;
	if (decode_utf8((const unsigned char *)line, bytes, chars, &count) != 0 || count > max_chars ||
			(!forward && !all_braille(chars, count)) || (code_bytes > 0 && code_bytes != count)) {
		free(chars);
		return TMB_EXIT_INPUT_INVALID;
	}
	/* Forward: each character's codes as the table's bits, or no array at
	   all when every character is plain. */
	if (code_bytes > 0) {
		int any = 0;
		typeform = malloc(count * sizeof(formtype));
		if (typeform == NULL) {
			free(chars);
			return TMB_EXIT_TRANSLATION;
		}
		for (size_t i = 0; i < count && status == TMB_EXIT_DONE; i++) {
			unsigned char code = (unsigned char)codes[i];
			if (code < TMB_EMPHASIS_CODE_PLAIN || code > TMB_EMPHASIS_CODE_PLAIN + TMB_EMPHASIS_ALL) {
				status = TMB_EXIT_INPUT_INVALID;
				break;
			}
			typeform[i] = typeform_for_flags(emphasis, code - TMB_EMPHASIS_CODE_PLAIN);
			any = any || typeform[i] != 0;
		}
		if (status != TMB_EXIT_DONE || !any) {
			free(typeform);
			typeform = NULL;
		}
		if (status != TMB_EXIT_DONE) {
			free(chars);
			return status;
		}
	}
	translated = forward ? write_braille(table, emphasis, chars, typeform, (int)count, &out)
						 : read_braille(table, emphasis, chars, (int)count, &out);
	if (translated && mode == TMB_MODE_BACK && strcmp(table_name(table), "hu-hu-g2.ctb") == 0)
		mend_hungarian_endings(chars, (int)count, &out);
	if (translated && mode == TMB_MODE_BACK && strcmp(table_name(table), "it-it-comp6.utb") == 0)
		mend_italian_slashes(&out);
	free(chars);
	free(typeform);
	if (!translated) return TMB_EXIT_TRANSLATION;
	/* Back: the flags of the emphasis read, for each character. */
	if (!forward && out.typeform != NULL) {
		flags = malloc((size_t)out.length + 1);
		if (flags == NULL) status = TMB_EXIT_TRANSLATION;
		for (int i = 0; flags != NULL && i < out.length; i++)
			flags[i] = (unsigned char)flags_for_typeform(emphasis, out.typeform[i]);
	}
	if (status == TMB_EXIT_DONE &&
			(write_line(output, out.chars, (size_t)out.length) != 0 ||
					write_codes(output, flags, (size_t)out.length) != 0))
		status = TMB_EXIT_OUTPUT;
	free_translation(&out);
	free(flags);
	return status;
}

/* MARK: - British shortforms with additions */

/*
 * What contracted British braille's table is given besides its own rules, in its own language, for writing. A shortform
 * may be "preceded and followed by additions provided there is no interference with spelling, the basic word retains its
 * original meaning, and the resultant word could not be mistaken for another word" (British Braille, 2004, 8.7.2:
 * "goodies", "greatest", "lettered"). liblouis 3.39.0 has 33 of them for whole words alone, and wrote "received" ⠗⠑⠉⠑⠊⠧⠫
 * and "greater" ⠛⠗⠂⠞⠻ on the iPhone; the older table in macOS has them anywhere, "lacrosse" ⠇⠁⠉⠗⠑ too (B282). With
 * these rules both write the same.
 */
static const char *const BRITISH_SHORTFORMS[] = {
	/* "Lower contractions should not be used at the beginning of a word when unspaced from" a sign of arithmetic (6.5.4),
	   ⠰ and ⠖, ⠶, ⠦, ⠲, or ⠤ (`british_sign`). */
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] en - 15-1345",
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] in - 24-1345",
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] be - 12-15",
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] con - 14-135-1345",
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] com - 14-135-134",
	"match \\x2830[\\x2816\\x2836\\x2826\\x2832\\x2824] dis - 145-24-234",
	/* "After", "blind", and "friend" are written out before a vowel, "aftereffects", "befriended", and "blinding" (8.7.3);
	   a rule with a condition comes before one of the same letters without. */
	"match - after [aeiouAEIOU] 1-124-2345-12456",
	"match - blind [aeiouAEIOU] 12-123-35-145",
	"match - friend [aeiouAEIOU] 124-1235-24-26-145",
	/* The same letters where they are not the word: "drafter", "furbelow", "lacrosse", "marabout", "muchacho", and
	   "paideia". */
	"match [dhlrwDHLRW] after - 1-124-2345-12456",
	"noback always furbelow 124-136-1235-12-15-123-246",
	"noback always lacross 123-1-14-1235-135-234-234",
	"noback always marabout 134-345-1-12-1256-2345",
	"match - much [aeiouAEIOU] 134-136-16",
	"match - paid %a 1234-1-24-145",
	/* Spelled out in the rule book's own list of words, Appendix III: "acrosses", which would read "acres", "perhapses",
	   and the name "Goodge". "Livingood" has "in" and "good" there. */
	"noback always acrosses 1-14-1235-135-234-234-15-234",
	"noback always perhapses 1234-12456-125-1-1234-234-15-234",
	"noback always goodge 1245-135-135-145-1245-15",
	"noback always livingood 123-24-1236-35-1245-145",
	/* Contracted there, or by 8.7.2, where both platforms' tables spell them: "belittle", "befriends", "suchlike",
	   "somesuch", "nonesuch", "musts", "musty", "musta", and "mustiness", but not "mustard" or "muster". */
	"noback word belittle 23-123-123",
	"noback always befriends 23-124-1235-234",
	"noback always suchlike 234-16-123-24-13-15",
	"noback always somesuch 5-234-234-16",
	"noback always nonesuch 1345-5-135-234-16",
	"match %[^_~]%<* must [asyASY]%[^_~.] 134-34",
	"match %[^_~]%<* must [iI][elnELN] 134-34",
	"noback always about 1-12",
	"noback always above 1-12-1236",
	"noback always according 1-14",
	"noback always across 1-14-1235",
	"noback always after 1-124",
	"noback always afternoon 1-124-1345",
	"noback always afterward 1-124-2456",
	"noback always blind 12-123",
	"noback always braille 12-1235-123",
	"noback always could 14-145",
	"noback always deceive 145-14-1236",
	"noback always deceiving 145-14-1236-1245",
	"noback always declare 145-14-123",
	"noback always declaring 145-14-123-1245",
	"noback always first 124-34",
	"noback always friend 124-1235",
	"noback always good 1245-145",
	"noback always great 1245-1235-2345",
	"noback always immediate 24-134-134",
	"noback always letter 123-1235",
	"noback always much 134-16",
	"noback always necessary 1345-15-14",
	"noback always paid 1234-145",
	"noback always perceive 1234-12456-14-1236",
	"noback always perceiving 1234-12456-14-1236-1245",
	"noback always perhaps 1234-12456-125",
	"noback always quick 12345-13",
	"noback always receive 1235-14-1236",
	"noback always receiving 1235-14-1236-1245",
	"noback always rejoice 1235-245-14",
	"noback always rejoicing 1235-245-14-1245",
	"noback always together 2345-1245-1235",
	"noback always would 2456-145",
	/* The table begins "sheart" with ⠋, a typing error, in liblouis 3.40.0 too: "d-disheartened" read "d-difheartened". */
	"noback partword sheart 234-125-15-345-2345",
};

/* What contracted American braille's table is given so. It writes "hafnium" ⠋⠁⠋⠝⠒⠥⠍, a typing error, and "Ch 5" ⠠⠡⠀⠼⠑,
   "Child 5", though the contraction of the abbreviation "cannot be used if there is no period" (the manual, 13.2c; B277). */
static const char *const AMERICAN_WORDS[] = {
	"match - hafnium - 125-1-124-1345-24-136-134",
	"match %[^_~]%<* ch %[^_] 14-125",
};

/*
 * "Com" in letters after a dash and the nonbreaking hyphen, as in "-com" (`spell_com`), in the English words of Korean braille. Its
 * tables include the American one, which took "com" away there, and nothing mends what they write. "—" is a Korean sign.
 */
static const char *const KOREAN_COM[] = {
	"noback always \\x2011com 36-14-135-134",
	"noback always \\x2013com 36-36-14-135-134",
	"noback always \\s\\x2013\\scom 36-36-14-135-134",
	"noback always \\s\\x2014\\scom 36-36-14-135-134",
	"noback always \\s-\\scom 36-36-14-135-134",
	"noback always \\s--\\scom 36-36-14-135-134",
};

/* MARK: - Marks without a word */

/*
 * What the tables are given that have six-dot cells for a mark only where it opens or closes a word or a number, and an
 * eight-dot cell for it everywhere else: Greek's "(" in "(%)", "(...)" and "f(x)", Hungarian's "’" in "O’Neill". No file of
 * TextMouth's holds eight dots, so one such mark failed the export of the whole book. Everywhere else, too, each is written
 * with the cells the same table has for it: an opening mark's as it opens, a closing one's as it closes.
 */
static const char *const GREEK_MARKS[] = {
	"noback always ( 2356",
	"noback always ) 2356",
	"noback always [ 12356",
	"noback always ] 23456",
	"noback always { 12346",
	"noback always } 13456",
	"noback always \\x00AB 236",
	"noback always \\x00BB 356",
	/* A straight double quote can have a symbol or a blank on both sides. See mend_greek_quotes. */
	/* The marks as books have them. The table knows the Greek question mark and semicolon only as U+037E and U+0387, which
	   Unicode takes for ";" and "·", the dash of dialogue only as "―", and no curled quotation marks. */
	"noback always ; 26",
	"noback always \\x00B7 23",
	"noback always \\x2013 6-36",
	"noback always \\x2014 6-36",
	"noback always \\x201C 6-236",
	"noback always \\x201D 356-3",
};

/* Hebrew and Yiddish, Ethiopic and Cantonese (World Braille Usage, 3rd ed., pp. 41, 171). */
static const char *const SQUARE_BRACKETS[] = {
	"noback always [ 6-2356",
	"noback always ] 2356-3",
};

/* Ethiopic's letters that the table lacks, ኈ to ጕ (the same, p. 40). Its numerals (p. 41) are rare and stay codes. */
static const char *const ETHIOPIC_LETTERS[] = {
	"noback always \\x1288 156-2456-26",
	"noback always \\x128A 156-2456-24",
	"noback always \\x128B 156-1346",
	"noback always \\x128C 156-2456-15",
	"noback always \\x128D 156-2456-136",
	"noback always \\x12B0 13-2456-26",
	"noback always \\x12B2 13-2456-24",
	"noback always \\x12B4 13-2456-15",
	"noback always \\x12B5 13-2456-136",
	"noback always \\x1310 1245-2456-26",
	"noback always \\x1314 1245-2456-15",
	"noback always \\x1315 1245-2456-136",
};

/* Cantonese's (the same, p. 171): "！" with a blank after it, as the table has "？", and "·" and "・" as it has "‧". There is
   a blank before an opening bracket and after a closing one (notes 1 and 2), and two brackets that meet share one. */
static const char *const CANTONESE_MARKS[] = {
	"noback always \\xFF01 2346-0",
	"noback always \\x00B7 56-23",
	"noback always \\x30FB 56-23",
	"noback correct \"][\" \"]\\s[\"",
	"noback correct _!$s[\"[\"] \"\\s[\"",
	"noback correct [\"]\"]!$s \"]\\s\"",
};

/*
 * National Taiwan Library, 國語點字自學手冊, 四, nos. 9 and 17 (dash and
 * square brackets, with a blank after a closing bracket before more text).
 * https://wwwacc.ntl.edu.tw/fp.asp?ctNode=759&fpage=cp&mp=10&xItem=1884
 * The en dash, which print has in ranges, is the English dash 36-36 of the
 * Taipei text, p. 132 (put_latin_letter).
 */
static const char *const TAIWAN_MARKS[] = {
	/* Both tables try 6,800 Chinese spelling corrections at each Latin letter,
	   slow enough to refuse a table at the Mac's speed check even in six dots.
	   None acts on these characters. Copy Latin runs in the correction pass
	   only (liblouis manual §§2.12-13, *), keeping each letter's position for
	   the ordinary translation. Leave square brackets to the rules below. */
	"attribute TMProse abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\\s.,:;!?'-()\\x0022"
		"\\x00AB\\x00BB\\x2010\\x2011\\x2012\\x2013\\x2014\\x2015\\x2018\\x2019\\x201A\\x201C\\x201D\\x201E\\x2026\\x2039\\x203A\\x2212",
	"noback correct [%TMProse.] *",
	"noback always \\x2013 36-36",
	"noback always \\x2014 5-2",
	"noback always [ 12346",
	"noback always ] 13456",
	"noback correct [\"]\"]$ld \"]\\s\"",
	/* The pronouns 你 妳 and 他 她 牠 祂. The Ministry of Education's 重編國語辭典修訂本
	   gives ㄋㄧˇ and ㄊㄚ. The Taipei text, pp. 63 and 78, prints the two syllables.
	   Only the computer table distinguishes the homophones with dots 7 and 8. */
	"noback always \\x4F60 1345-16-4",
	"noback always \\x59B3 1345-16-4",
	"noback always \\x4ED6 124-345-3",
	"noback always \\x5979 124-345-3",
	"noback always \\x7260 124-345-3",
	"noback always \\x7942 124-345-3",
};

/*
 * Persian's, by the manual (`is_persian_letter`): quotation marks (p. 35), the line of a fraction (p. 40), where a simple
 * one has its lower number lowered instead, and the degree sign (pp. 182 and 203). For the dash see World Braille Usage, p. 72.
 * After a silent heh the hamza of the ezafe is a yeh of its own, خانه ی (p. 57). The apostrophe between letters already has
 * dot 3. The manual gives & and ^ one sign in American computer braille and another in British (pp. 210 and 214), so in
 * prose they stay codes.
 */
static const char *const PERSIAN_MARKS[] = {
	"noback pass2 @2367 @236",
	"noback pass2 @3567 @356",
	"noback midnum / 34",
	"noback always \\x00B0 356",
	"noback always \\x2014 36-36",
	"noback correct \"\\x0647\\x0654\" \"\\x0647\\s\\x06CC\"",
	"noback correct \"\\x06C0\" \"\\x0647\\s\\x06CC\"",
};

/* Hungarian's: "’" that closes no word is its apostrophe, which the table writes as "'". */
static const char *const HUNGARIAN_MARKS[] = {
	"noback always \\x2018 236",
	"noback always \\x2019 6-3",
	"noback always \\x201E 236",
	/* The letter of a foreign name, "Łódź", as the table's "ž", the corner of a frame as its other corners, and a frame's
	   two slanting lines as a character that the table doesn't know. */
	"noback always \\x017A 126",
	"noback always \\x2512 2356",
	"noback always \\x2571 26",
	"noback always \\x2572 26",
	/* Between a letter and a dash the table takes a mark's own cell, a bracket's and "ź" too, whatever the rules above say. */
	"noback pass2 [@23567]@36-36 @236",
	"noback pass2 [@47]@36-36 @6-3",
	"noback pass2 [@1268]@36-36 @236",
	"noback pass2 [@134568]@36-36 @126",
	"noback pass2 [@18]@36-36 @26",
	"noback pass2 [@123567]@36-36 @46-2346",
	"noback pass2 [@234567]@36-36 @46-1356",
};

/*
 * The capitals of Bashkir's nine letters that Russian hasn't. The table builds on the Russian one, which writes a capital as
 * its small letter, but gives these dot 7, so that a book with "Һәм" at the beginning of a sentence couldn't be exported.
 * Here are the cells of the small letters, with the table's dot 9, which tells them from Latin letters and is in no output.
 */
static const char *const BASHKIR_CAPITALS[] = {
	"noback always \\x04D8 3459",
	"noback always \\x04E8 1269",
	"noback always \\x04A0 1469",
	"noback always \\x0492 124569",
	"noback always \\x04AA 349",
	"noback always \\x0498 3469",
	"noback always \\x04BA 12369",
	"noback always \\x04AE 134569",
	"noback always \\x04A2 14569",
};

/*
 * Swedish's angle quotation marks, with the cells of liblouis 3.39's plain Swedish: macOS's older tables know none of the
 * four, and those of 3.39 that write foreign letters exactly have eight dots for "‹" and "›".
 */
static const char *const SWEDISH_MARKS[] = {
	"noback always \\x00AB 56",
	"noback always \\x00BB 2356-12",
	"noback always \\x2039 5",
	"noback always \\x203A 5",
};

/*
 * Italian's accented capitals, each the capital sign and the cell of the small letter (Codice Braille Italiano, Biblioteca
 * Italiana per i Ciechi "Regina Margherita", 2022, signs 1, 3 and 6). The pack's table knows "È" alone, and macOS's none:
 * "CITTÀ" was written " CITT " and read "CITTà".
 */
static const char *const ITALIAN_CAPITALS[] = {
	"base uppercase \\x00C0 \\x00E0",
	"base uppercase \\x00C8 \\x00E8",
	"base uppercase \\x00C9 \\x00E9",
	"base uppercase \\x00CC \\x00EC",
	"base uppercase \\x00D2 \\x00F2",
	"base uppercase \\x00D9 \\x00F9",
};

/* Italian's quotation marks, opening ⠦ and closing ⠴ whether print has « », " " or “ ” (the same code, sign 22), and a dash
   inside a word, the table's own ⠤⠤, for ⠸⠤ ends its underlining. The tables wrote a blank for each. */
static const char *const ITALIAN_MARKS[] = {
	/* macOS's older table wrote the slash as a full stop. Use the same
	   cell as the pack, so either device can read the other's paths. */
	"noback always / 34",
	"noback always \\x201C 236",
	"noback always \\x201D 356",
	"noback always \\x00AB 236",
	"noback always \\x2013 36-36",
	"noback always \\x2014 36-36",
};

/* Italian's "ì" ⠌, which the table also has for "/", and its apostrophe, at the end of a word. Only the first word of a
   paragraph read "così", any other "cos/", and "un po' di" read "un po 'di". macOS's table read "ss" as "§". */
static const char *const ITALIAN_WORDS_READ[] = {
	"nofor pass3 _$l[@34]$sp @34c",
	"nofor pass3 _$l[@34]@2356 @34c",
	"nofor pass3 _$l[@34]~ @34c",
	/* After a capital sign, with or without the table's own pass2 marker.
	   "always" lets liblouis apply capitals, where "context" gave "COSì". */
	"nofor pass3 @46[@34a] @34c",
	"nofor pass3 @46[@34] @34c",
	"nofor always \\x00EC 34c",
	"nofor pass3 _$l[@3]$s @3c",
	"nofor pass3 _$l[@3]~ @3c",
	"nofor context @3c \"'\"",
	"nofor always ss 234-234",
};

/* A raised 1 in macOS's Norwegian, of liblouis 3.34; these are the cells of 3.39's. */
static const char *const NORWEGIAN_RAISED_ONE[] = {
	"noback pass2 @1-27 @46-1",
};

/*
 * What contracted Hungarian is given for reading, where a rule with "nofor" acts. The table's list of exceptions has words
 * made of two one-cell words, such as "csakis" of cs (csak) and i (is), and reads the two cells so inside "kicsi", "csiga"
 * and "kacsint" too. There each goes back to its letters, after the table has read its longer forms ("csakilyen") and parted
 * the article from its word. In "dehogyis" and "dehogynem" the first two cells do mean "dehogy" (B317). The words are of
 * "16 egyjegyű rövidítés" in the Hungarian Braille Committee's Magyar nagy rövid írás szabálykönyv
 * (https://liblouis.io/braille-specs/hungarian/). `_$l` looks back one letter, and `$l` after the brackets ahead one.
 */
#define AFTER_LETTER(word, letters) "nofor correct _$l[\"" word "\"] \"" letters "\""
#define WITHIN_WORD(word, letters) AFTER_LETTER(word, letters), "nofor correct [\"" word "\"]$l \"" letters "\""
static const char *const HUNGARIAN_WORDS_READ[] = {
	WITHIN_WORD("csakis", "csi"), WITHIN_WORD("CSAKIS", "CSI"),
	WITHIN_WORD("csak\\x00EDgy", "cs\\x00ED"), WITHIN_WORD("CSAK\\x00CDGY", "CS\\x00CD"),
	WITHIN_WORD("csak\\x00FAgy", "cs\\x00FA"), WITHIN_WORD("CSAK\\x00DAGY", "CS\\x00DA"),
	AFTER_LETTER("nemcsak", "ncs"), AFTER_LETTER("NEMCSAK", "NCS"),
	AFTER_LETTER("nemde", "nd"), AFTER_LETTER("NEMDE", "ND"),
	AFTER_LETTER("dehogy", "dh"), AFTER_LETTER("DEHOGY", "DH"),
};
#undef WITHIN_WORD
#undef AFTER_LETTER

/* The dots of `cell`, one of the 64 of six dots, as a rule of liblouis's names them, "1234", or "0" for none, in `names`. */
static void
name_dots(widechar cell, char names[7]) {
	int length = 0;
	for (int dot = 0; dot < 6; dot++)
		if (cell & (1u << dot)) names[length++] = (char)('1' + dot);
	if (length == 0) names[length++] = '0';
	names[length] = '\0';
}

/*
 * Gives `table` our own rules for writing, or for reading (`is_read`), before its first use, after which liblouis takes none.
 * Returns 1, or 0 when it can't be loaded or doesn't take one. A table that is read has none of those for writing: "noback"
 * keeps a rule itself from the reading, but liblouis still notes each cell as a sign, and then read Welsh ⠇⠄, "l'", as "£'".
 * - Every table writes a braille cell in the print as itself, as most do by liblouis's braille-patterns.cti, whose rules
 *   these are. Some sixty, Akkadian's among them, have none, and wrote the code of a character they lack (B283).
 * - Contracted British and American braille have rules of their own, above, and so have the marks of some tables.
 * - Contracted Hungarian alone has rules for reading.
 */
static int
add_rules(const char *table, int is_read) {
	static const struct {
		const char *table;
		const char *const *rules;
		size_t count;
		int is_read;
	} added[] = {
#define RULES(list) list, sizeof list / sizeof list[0]
			{"en_GB.tbl", RULES(BRITISH_SHORTFORMS)},
			{"en_US.tbl", RULES(AMERICAN_WORDS)},
			{"ko-g2.ctb", RULES(KOREAN_COM)},
			{"ko-2006-g2.ctb", RULES(KOREAN_COM)},
			{"el.ctb", RULES(GREEK_MARKS)},
			{"he-IL.utb", RULES(SQUARE_BRACKETS)},
			{"yi.utb", RULES(SQUARE_BRACKETS)},
			{"gez.tbl", RULES(SQUARE_BRACKETS)},
			{"gez.tbl", RULES(ETHIOPIC_LETTERS)},
			{"zh-hk.ctb", RULES(SQUARE_BRACKETS)},
			{"zh_HK.tbl", RULES(SQUARE_BRACKETS)},
			{"zh-hk.ctb", RULES(CANTONESE_MARKS)},
			{"zh_HK.tbl", RULES(CANTONESE_MARKS)},
			{"zh-tw.ctb", RULES(TAIWAN_MARKS)},
			{"zh_TW.tbl", RULES(TAIWAN_MARKS)},
			{"fa-ir-g1.utb", RULES(PERSIAN_MARKS)},
			/* The iPhone's two tables, and the names macOS has for them. */
			{"hu-hu-g1.ctb", RULES(HUNGARIAN_MARKS)},
			{"hu-hu-g2.ctb", RULES(HUNGARIAN_MARKS)},
			{"hu.tbl", RULES(HUNGARIAN_MARKS)},
			{"hu-hu-g2.ctb", RULES(HUNGARIAN_WORDS_READ), 1},
			{"ba.utb", RULES(BASHKIR_CAPITALS)},
			{"sv-g0.utb", RULES(SWEDISH_MARKS)},
			{"sv-g1.ctb", RULES(SWEDISH_MARKS)},
			{"sv-g2.ctb", RULES(SWEDISH_MARKS)},
			{"sv-6g0d.utb", RULES(SWEDISH_MARKS)},
			{"sv-6g0p.utb", RULES(SWEDISH_MARKS)},
			{"sv-6g1d.ctb", RULES(SWEDISH_MARKS)},
			{"sv-6g2d.ctb", RULES(SWEDISH_MARKS)},
			{"it-it-comp6.utb", RULES(ITALIAN_CAPITALS)},
			{"it-it-comp6.utb", RULES(ITALIAN_MARKS)},
			{"it-it-comp6.utb", RULES(ITALIAN_CAPITALS), 1},
			{"it-it-comp6.utb", RULES(ITALIAN_WORDS_READ), 1},
			{"no-no-g0.utb", RULES(NORWEGIAN_RAISED_ONE)},
			{"no-no-g1.ctb", RULES(NORWEGIAN_RAISED_ONE)},
			{"no-no-g2.ctb", RULES(NORWEGIAN_RAISED_ONE)},
			{"no-no-g3.ctb", RULES(NORWEGIAN_RAISED_ONE)},
			{"no.tbl", RULES(NORWEGIAN_RAISED_ONE)},
#undef RULES
	};
	for (widechar cell = 0x2800; cell < 0x2840 && !is_read; cell++) {
		char dots[7];
		char rule[32];
		name_dots(cell, dots);
		snprintf(rule, sizeof rule, "noback sign \\x%04X %s", (unsigned)cell, dots);
		if (!lou_compileString(table, rule)) return 0;
	}
	for (size_t k = 0; k < sizeof added / sizeof added[0]; k++) {
		if (added[k].is_read != is_read || strcmp(table_name(table), added[k].table) != 0) continue;
		for (size_t i = 0; i < added[k].count; i++)
			if (!lou_compileString(table, added[k].rules[i])) return 0;
	}
	return 1;
}

/* MARK: - The interface (include/TextMouthBrailleLibrary.h) */

/*
 * Loads `table` with liblouis's errors alone logged, as the header says.
 */
int
tmb_load_table(const char *table, tmb_mode mode) {
	/* liblouis's warnings would only slow a long book down; errors stay. */
	lou_setLogLevel(LOU_LOG_ERROR);
	/* The comparison mode reads with liblouis's own table, without any rule of ours. */
	return (mode == TMB_MODE_BACK_LIBLOUIS || add_rules(table, mode == TMB_MODE_BACK)) && lou_checkTable(table) != 0;
}

/* Frees every table liblouis loaded, as the header says. */
void
tmb_unload_tables(void) {
	lou_free();
}

/*
 * Translates each record of `input` into `output`, as the header says: looks
 * up the table's emphasis first (`look_up_emphasis`), then reads the
 * protocol's header and translates record by record, stopping between two
 * records when the caller's `should_stop` says so and after one whose output
 * passed the caller's cap. Returns the status.
 */
int
tmb_translate_stream(const char *table, tmb_mode mode, FILE *input, FILE *output, const tmb_limits *limits) {
	const tmb_limits none = {0, 0, NULL, NULL};
	const tmb_limits *allowed = limits != NULL ? limits : &none;
	/* A record's most characters: the caller's, never past MAX_LINE, which
	   keeps every room `translate` asks for far below INT_MAX. */
	size_t max_chars = allowed->max_record_chars == 0 || allowed->max_record_chars > MAX_LINE
			? MAX_LINE
			: allowed->max_record_chars;
	int forward = mode == TMB_MODE_FORWARD;
	table_emphasis emphasis;
	char *line = NULL;
	char *codes = NULL;
	size_t line_capacity = 0;
	size_t codes_capacity = 0;
	ssize_t got;
	int status = TMB_EXIT_DONE;
	if (mode != TMB_MODE_FORWARD && mode != TMB_MODE_BACK && mode != TMB_MODE_BACK_LIBLOUIS) return TMB_EXIT_USAGE;
	look_up_emphasis(table, &emphasis);
	if (forward) emphasis.computer_signs = computer_signs(table);
	/* Only these tables need the fallback. Reading and the English writing passes use no such sign. */
	if (forward && emphasis.rules == RULES_OTHER && !look_up_unknown_sign(table, &emphasis)) return TMB_EXIT_TRANSLATION;
	if (forward) look_up_typeset_marks(table, &emphasis);
	/* With no code known, `read_braille` reads by liblouis alone, and
	   `back` reports only the readable classes, as before the passes. */
	for (size_t k = 0; mode == TMB_MODE_BACK_LIBLOUIS && k < EMPHASIS_CLASS_COUNT; k++) emphasis.code[k] = CODE_NONE;
	/* The header: an input of another protocol is not read at all. */
	got = getline(&line, &line_capacity, input);
	if (got == -1 || !is_header(line, (size_t)got))
		status = ferror(input) ? TMB_EXIT_INPUT_UNREADABLE : TMB_EXIT_PROTOCOL;
	else if (fputs(TMB_PROTOCOL_HEADER "\n", output) == EOF)
		status = TMB_EXIT_OUTPUT;
	while (status == TMB_EXIT_DONE && (got = getline(&line, &line_capacity, input)) != -1) {
		ssize_t code_bytes;
		/* The caller may stop the translation between two records. */
		if (allowed->should_stop != NULL && allowed->should_stop(allowed->context) != 0) {
			status = TMB_EXIT_STOPPED;
			break;
		}
		/* Every text line has its code line; an input that ends between
		   them was cut short. */
		code_bytes = getline(&codes, &codes_capacity, input);
		if (code_bytes == -1) {
			status = ferror(input) ? TMB_EXIT_INPUT_UNREADABLE : TMB_EXIT_INPUT_INVALID;
			break;
		}
		status = translate_record(
				table, mode, &emphasis, line, (size_t)got, codes, (size_t)code_bytes, max_chars, output);
		/* The caller's cap on the output, checked once each record is written. */
		if (status == TMB_EXIT_DONE && allowed->max_output_bytes > 0) {
			off_t written = ftello(output);
			if (written < 0)
				status = TMB_EXIT_OUTPUT;
			else if ((uint64_t)written > (uint64_t)allowed->max_output_bytes)
				status = TMB_EXIT_OUTPUT_CAP;
		}
	}
	/* A read error ends the loop as the end of the file does. */
	if (status == TMB_EXIT_DONE && ferror(input)) status = TMB_EXIT_INPUT_UNREADABLE;
	free(line);
	free(codes);
	return status;
}

/* MARK: - In memory, in the caller's process */

/*
 * The full path of the table `name` in the folder `folder`, which the caller
 * frees, or NULL when the two cannot name a table there that liblouis would
 * load as one: the folder must be an absolute path holding no comma (liblouis
 * splits a list of tables at commas), the name must be bare
 * (`tmb_is_bare_table_name`), and the path must be a regular file. liblouis
 * resolves a table's includes beside the table that includes them first
 * (resolveSubtable), so the bundle's tables and their includes all come from
 * this one folder, with no current folder or LOUIS_TABLEPATH, which a process
 * that is not the helper must not change.
 */
static char *
table_path(const char *folder, const char *name) {
	struct stat info;
	size_t length;
	char *path;
	if (folder == NULL || name == NULL || folder[0] != '/' || strchr(folder, ',') != NULL ||
			!tmb_is_bare_table_name(name))
		return NULL;
	length = strlen(folder) + strlen(name) + 2;
	path = malloc(length);
	if (path == NULL) return NULL;
	snprintf(path, length, "%s/%s", folder, name);
	if (stat(path, &info) != 0 || !S_ISREG(info.st_mode)) {
		free(path);
		return NULL;
	}
	return path;
}

/*
 * Translates the request's input with the table loaded from `path` into
 * `*response`: the input read from memory (fmemopen) and the output written
 * to memory (open_memstream), through `tmb_translate_stream` within the
 * request's limits. The output is kept only when the translation is done.
 */
static void
translate_in_memory(const char *path, const tmb_request *request, tmb_response *response) {
	char *buffer = NULL;
	size_t size = 0;
	FILE *input;
	FILE *output;
	int status;
	/* An empty input lacks the protocol's header, as an empty file does
	   (fmemopen takes no empty buffer). */
	if (request->input == NULL || request->input_length == 0) {
		response->status = TMB_EXIT_PROTOCOL;
		return;
	}
	/* Read only: fmemopen's buffer is not const, but "rb" never writes it. */
	input = fmemopen((void *)request->input, request->input_length, "rb");
	if (input == NULL) {
		response->status = TMB_EXIT_INPUT_UNREADABLE;
		return;
	}
	output = open_memstream(&buffer, &size);
	if (output == NULL) {
		fclose(input);
		response->status = TMB_EXIT_OUTPUT;
		return;
	}
	status = tmb_translate_stream(path, request->mode, input, output, &request->limits);
	fclose(input);
	/* Closing the stream sets the buffer and its size. */
	if (fclose(output) != 0 && status == TMB_EXIT_DONE) status = TMB_EXIT_OUTPUT;
	if (status == TMB_EXIT_DONE) {
		response->output = buffer;
		response->output_length = size;
	} else {
		free(buffer);
	}
	response->status = status;
}

/*
 * Translates `request` into `*response` in this process, as the header says:
 * the table loaded from the request's folder by its full path, the check or
 * the translation in memory, and every table liblouis loaded freed however it
 * ends, as a run of the helper ends, so nothing is kept from one call to the
 * next.
 */
void
tmb_translate(const tmb_request *request, tmb_response *response) {
	char *path = table_path(request->tables_folder, request->table);
	memset(response, 0, sizeof *response);
	if (path == NULL || !tmb_load_table(path, request->mode))
		response->status = TMB_EXIT_TABLE;
	else if (request->mode == TMB_MODE_CHECK)
		response->status = TMB_EXIT_DONE;
	else
		translate_in_memory(path, request, response);
	tmb_unload_tables();
	free(path);
}
