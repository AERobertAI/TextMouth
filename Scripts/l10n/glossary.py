#!/usr/bin/env python3
"""glossary.py: the translation glossary (Scripts/l10n/glossary.json) and the matching the translation tools do with it.
Standard library only.

The file holds two things:
- `doNotTranslate`: names that stay as written in every language (TextMouth, VoiceOver, EPUB, ...). A translation of an
  English text that has one of them must have it too (`Glossary.missing_names`), and a text with nothing but such
  names, placeholders, numbers, and punctuation may be left as the English (`Glossary.nothing_to_translate`).
- `terms`: the interface's own words with their translation per language, each `{"term": "Library", "note": "...",
  "translations": {"es": {"text": "Biblioteca", "check": true, "note": "...", "match": ["bibliotec"]}}}`. `check` marks a
  translation a native speaker should look at first; `match` (optional) lists the stems that show a translation used
  the term, for a word that inflects (without it, the `text` and its slash-separated alternatives are looked for). `todo` hands the terms found in a string's English to the translator
  (`Glossary.terms_in`), and `check` warns when a translation does not use a term's translation
  (`Glossary.unused_terms`): a warning only, since a language inflects (Spanish "marcador", "marcadores").

A language code is looked up as given, then without its region or script, so `es-419` uses Spanish's terms.

How a term is found in a text:
- never inside a do-not-translate name: "Windows-1252" is the name `Windows`, not the term `Window`;
- a term marked `"ordinary": true` is a command or an adjective that is also an everyday word (Close, Open, Done, Play, Next,
  Add, Delete, ...), so "close to the end" is not a use of Close. It is found only as a whole label ("Close", "Open...") or in
  a title-case phrase ("Close Window", "Open %@ in TextMouth"), which is how a menu item or a button is written. Nouns (Library,
  Bookmark, Chapter) are found anywhere, in any case.
"""
import functools
import json
import re
import sys
import unicodedata
from pathlib import Path

import catalog

sys.dont_write_bytecode = True

GLOSSARY_PATH = Path(__file__).resolve().parent / "glossary.json"
# The scripts that write words without spaces between them: Hangul (jamo, compatibility jamo, and syllables), the kana,
# the CJK ideographs with their extension A and compatibility forms, and the halfwidth and fullwidth forms. Japanese,
# Chinese, and Korean put a particle or the next word straight against a name ("TextMouthは", "TextMouth가", "在Mac上"),
# so a letter of these scripts beside a name never makes it part of another word.
_SPACELESS = "ᄀ-ᇿ぀-ヿ㄰-㆏㐀-䶿一-鿿가-힯豈-﫿＀-￯"
# A word character that would join a name into a longer word: any but those of the scripts above.
_JOINING = r"[^\W" + _SPACELESS + r"]"
# Compiled once for whole-word boundary checks, avoiding compiling the large CJK charset into every word pattern.
_JOINING_MATCH = re.compile(_JOINING).match
# What may follow a name or term in a text without making it another word: an optional plural `s` (or an inflectional
# ending of the language, see `_word_pattern`), then no joining word character.
_WORD_END = r"(?:s)?(?!" + _JOINING + r")"


@functools.lru_cache(maxsize=None)
def _is_joining(character):
    """Whether `character` joins an adjacent name or term into a longer word (see `_JOINING`)."""
    return bool(_JOINING_MATCH(character))


class GlossaryError(ValueError):
    """The glossary file cannot be read or is malformed; the message says where."""


def _fold(text):
    """`text` lower-cased with its accents removed, so "Biblioteca" and "bibliotecas" and "Índice" and "indice" match."""
    if text.isascii():
        return text.lower()
    decomposed = unicodedata.normalize("NFD", text.casefold())
    return "".join(character for character in decomposed if not unicodedata.combining(character))


@functools.lru_cache(maxsize=4096)
def _fold_fragment(text):
    """Cached `_fold` for glossary term fragments, which `unused_terms` tests against every translation."""
    return _fold(text)


def _has_whole_word(word, text):
    """Whether `word` stands as a whole word (with an optional plural `s`) in `text`, case-sensitively."""
    if not word or word not in text:
        return False
    step, length = len(word), len(text)
    start = 0
    while True:
        pos = text.find(word, start)
        if pos < 0:
            return False
        if pos == 0 or not _is_joining(text[pos - 1]):
            end = pos + step
            if end == length or not _is_joining(text[end]):
                return True
            if text[end] == "s" and (end + 1 == length or not _is_joining(text[end + 1])):
                return True
        start = pos + 1


def _sub_whole_word(word, replacement, text):
    """`text` with each whole-word occurrence of `word` (with an optional plural `s`) replaced by `replacement`."""
    if not word or word not in text:
        return text
    step, length = len(word), len(text)
    parts, copied, start = [], 0, 0
    while True:
        pos = text.find(word, start)
        if pos < 0:
            break
        if pos == 0 or not _is_joining(text[pos - 1]):
            end = pos + step
            if end < length and text[end] == "s" and (end + 1 == length or not _is_joining(text[end + 1])):
                end += 1
            elif end < length and _is_joining(text[end]):
                start = pos + 1
                continue
            parts.append(text[copied:pos])
            parts.append(replacement)
            copied = start = end
            continue
        start = pos + 1
    if not parts:
        return text
    parts.append(text[copied:])
    return "".join(parts)


@functools.lru_cache(maxsize=None)
def _bare_icase_pattern(word):
    """Case-insensitive pattern for `word` plus an optional plural `s`, without `_JOINING` lookarounds."""
    return re.compile(re.escape(word) + r"(?:s)?", re.IGNORECASE)


def _has_whole_word_icase(word, text, text_cf=None):
    """Whether `word` stands as a whole word (with an optional plural `s`) in `text`, ignoring case."""
    if not word:
        return False
    if word.isascii():
        haystack_cf = text.casefold() if text_cf is None else text_cf
        if word.lower() not in haystack_cf:
            return False
    pattern = _bare_icase_pattern(word)
    length, pos = len(text), 0
    while True:
        match = pattern.search(text, pos)
        if match is None:
            return False
        start, end = match.span()
        if (start == 0 or not _is_joining(text[start - 1])) and (end == length or not _is_joining(text[end])):
            return True
        pos = start + 1


def _name_in_translation(name, translation, language):
    """Whether `name` appears in `translation` under `language`'s name rule (whole word, or with an allowed ending)."""
    rule = catalog.name_rule(language)
    if rule is None:
        return _has_whole_word(name, translation)
    # Most translations keep the name uninflected, so check the whole-word form before compiling the rule regex.
    if _has_whole_word(name, translation):
        return True
    # Every inflected form still begins with `name` or its shortest stem; skip regex work when that prefix is absent.
    _, stem_endings = rule
    prefix = name
    for last, _ in stem_endings:
        if name.endswith(last) and len(name) > len(last) and len(name) - len(last) < len(prefix):
            prefix = name[:-len(last)]
    if prefix not in translation:
        return False
    return bool(_compiled_word_pattern(name, 0, rule).search(translation))


@functools.lru_cache(maxsize=None)
def _compiled_word_pattern(text, flags, rule):
    """The compiled pattern of `_word_pattern` for a language's name rule (`catalog.name_rule`; None keeps whole words),
    cached by rule so languages that share one (or keep whole words) share one compiled regular expression. Kept once
    made: `check` asks for the same few hundred patterns millions of times, and building each again was most of its time
    on an eleven-language catalog."""
    if rule is None:
        return re.compile(r"(?<!" + _JOINING + r")" + re.escape(text) + _WORD_END, flags)
    ending, stem_endings = rule
    # The name with one of the language's endings or a plural `s`, or with its last letters replaced where the language's
    # spelling changes them ("iPhon" and "ie"); then, as for a whole word, no joining word character.
    forms = [re.escape(text) + r"(?:" + (ending + r"|" if ending else r"") + r"s)?"]
    forms += [re.escape(text[:-len(last)]) + r"(?:" + replacement + r")"
              for last, replacement in stem_endings if text.endswith(last) and len(text) > len(last)]
    return re.compile(r"(?<!" + _JOINING + r")(?:" + r"|".join(forms) + r")(?!" + _JOINING + r")", flags)


def _word_pattern(text, flags=0, language=None):
    """A regular expression for `text` standing as a word of its own (with an optional plural `s`, and the endings
    `language` gives a name: see `catalog.name_rule`). Japanese, Chinese, or Korean text right beside it counts as a word
    edge (see _SPACELESS); a Latin or Cyrillic letter does not, unless it is an ending of `language`."""
    return _compiled_word_pattern(text, flags, catalog.name_rule(language))


# The words a title-case phrase leaves in lower case ("Open Without the Index", "Open %@ in TextMouth").
_SMALL_WORDS = frozenset("a an the of to in on for and or with without from by at as into".split())
# What ends a label without being part of it: an ellipsis, a colon, and sentence punctuation.
_LABEL_END = re.compile(r"[\s.…:?!]+\Z")
_WORD = re.compile(r"[^\W\d_][\w'’]*")


def is_title_case(text):
    """Whether the words of `text` (leaving out placeholders and the small words a title keeps in lower case) all start with a
    capital letter, as a menu item or a button is written, and there is at least one: "Close Window" is, "close to the end"
    and "Close to the end" are not."""
    words = [word for word in _WORD.findall(_without_placeholders(text)) if word.casefold() not in _SMALL_WORDS]
    return bool(words) and all(word[0].isupper() for word in words)


def _without_placeholders(text):
    """`text` with its placeholders replaced by spaces."""
    return " ".join(catalog.literal_pieces(text))


def is_whole_label(text, term):
    """Whether `text` is `term` alone, in any case, with at most an ellipsis, a colon, or a sentence mark after it."""
    return _LABEL_END.sub("", text.strip()).casefold() == term.casefold()


class Glossary:
    """A glossary: `names` (the do-not-translate list) and `terms` (its entries, as loaded)."""

    def __init__(self, names=(), terms=()):
        self.names = list(names)
        self.terms = list(terms)
        # mask_names' answers by text: `check` masks the same English once for every term it looks for (4.8 million
        # times for 46,715 strings on November 20, 2026), and the names never change once a glossary is made.
        self._masked = {}
        # Derived properties of a masked text (casefolded text, title-case flag, stripped whole-label text), computed
        # once per English text instead of once per glossary term.
        self._masked_meta = {}
        # names_in's answers by text: `check` asks for the same English text's names once per language.
        self._names = {}
        # _terms_found's answers by text: `check` looks for the same terms in one English text once for each language,
        # and the terms never change once a glossary is made either.
        self._found = {}

    # ---- reading ----

    @classmethod
    def load(cls, path=GLOSSARY_PATH):
        """The glossary in the file `path`; an empty one when the file does not exist. A GlossaryError when it cannot be
        read or does not have the shape described above."""
        try:
            data = json.loads(Path(path).read_text(encoding="utf-8"))
        except FileNotFoundError:
            return cls()
        except (OSError, ValueError) as error:
            raise GlossaryError(f"cannot read the glossary {path}: {error}")
        glossary = cls(data.get("doNotTranslate", []), data.get("terms", []))
        problems = glossary.problems()
        if problems:
            raise GlossaryError(f"the glossary {path} is malformed: " + "; ".join(problems))
        return glossary

    def problems(self):
        """The sentences that say what is wrong with the glossary's shape: a name that is not text, a term without text, a
        term listed twice, a translation without its text, or a `check` that is not true or false."""
        problems = []
        for name in self.names:
            if not (isinstance(name, str) and name.strip()):
                problems.append(f"doNotTranslate holds {name!r}, which is not a name")
        seen = set()
        for term in self.terms:
            label = term.get("term") if isinstance(term, dict) else term
            if not (isinstance(label, str) and label.strip()):
                problems.append(f"a term has no `term` text: {term!r}")
                continue
            if label in seen:
                problems.append(f"the term {label!r} is listed twice")
            seen.add(label)
            translations = term.get("translations", {})
            if not isinstance(translations, dict):
                problems.append(f"the term {label!r}: `translations` must be an object by language")
                continue
            for language, entry in translations.items():
                if not (isinstance(entry, dict) and isinstance(entry.get("text"), str) and entry["text"].strip()):
                    problems.append(f"the term {label!r} in {language}: needs a `text`")
                elif not isinstance(entry.get("check", False), bool):
                    problems.append(f"the term {label!r} in {language}: `check` must be true or false")
                elif not (isinstance(entry.get("match", []), list)
                          and all(isinstance(piece, str) and piece.strip() for piece in entry.get("match", []))):
                    problems.append(f"the term {label!r} in {language}: `match` must be a list of text")
            if not isinstance(term.get("ordinary", False), bool):
                problems.append(f"the term {label!r}: `ordinary` must be true or false")
        return problems

    def warnings(self):
        """The sentences about the glossary that are worth a look but do not make it unusable: two terms that share one
        translation in a language (a translator cannot tell them apart, as Index and Table of Contents were both Índice),
        compared in lower case and without accents."""
        warnings = []
        for language in sorted({language for term in self.terms for language in term.get("translations", {})}):
            by_text = {}
            for term in self.terms:
                entry = term.get("translations", {}).get(language)
                if entry:
                    by_text.setdefault(_fold(entry["text"]), []).append((term["term"], entry["text"]))
            for terms in by_text.values():
                if len(terms) > 1:
                    names = " and ".join(repr(name) for name, _ in terms)
                    warnings.append(f"in {language} the terms {names} share the translation {terms[0][1]!r}")
        return warnings

    # ---- what a text holds ----

    def mask_names(self, text, language=None):
        """`text` with each do-not-translate name (and any ending `language` attaches) replaced by a space, so that a
        term is never found inside one. A name whose letters the text doesn't hold can't match a whole word (the pattern
        is case-sensitive), so it is passed over unread; a language's own forms may change a name's last letters
        ("iPhonie"), so with a language every name's pattern is run."""
        rule = catalog.name_rule(language)
        key = text if rule is None else (text, rule)
        if key in self._masked:
            return self._masked[key]
        masked = text
        if rule is None:
            for name in self.names:
                masked = _sub_whole_word(name, " ", masked)
        else:
            for name in self.names:
                masked = _word_pattern(name, language=language).sub(" ", masked)
        self._masked[key] = masked
        return masked

    def _meta_for(self, english, language=None):
        """Cached (masked, masked_cf, title_case, whole_label_cf) for `english` so `term_in` computes them once."""
        rule = catalog.name_rule(language)
        key = english if rule is None else (english, rule)
        meta = self._masked_meta.get(key)
        if meta is None:
            masked = self.mask_names(english, language)
            meta = (masked, masked.casefold(), is_title_case(masked), _LABEL_END.sub("", masked.strip()).casefold())
            self._masked_meta[key] = meta
        return meta

    def term_in(self, term, english, language=None):
        """Whether `term` (a glossary entry) is found in `english`: as a word of its own, in any case, with an optional
        plural `s`, outside the do-not-translate names (with any ending `language` attaches); and, for an `ordinary`
        term, only as a whole label or in a title-case phrase (see the module's note)."""
        text, text_cf, title_case, whole_label_cf = self._meta_for(english, language)
        label = term["term"]
        if not term.get("ordinary"):
            return _has_whole_word_icase(label, text, text_cf)
        return whole_label_cf == label.casefold() or (title_case and _has_whole_word(label, text))

    def names_in(self, text, language=None):
        """The do-not-translate names `text` holds (with any ending `language` attaches), in the glossary's order (case
        matters: "VoiceOver" is not "voiceover")."""
        rule = catalog.name_rule(language)
        if rule is None:
            found = self._names.get(text)
            if found is None:
                found = [name for name in self.names if _has_whole_word(name, text)]
                self._names[text] = found
            return list(found)
        return [name for name in self.names if _word_pattern(name, language=language).search(text)]

    def missing_names(self, english, translation, language=None):
        """The names the English holds that `translation` (in `language`, when given) lacks."""
        return [name for name in self.names_in(english) if not _name_in_translation(name, translation, language)]

    def nothing_to_translate(self, english, language=None):
        """Whether `english` has nothing to put in another language: only do-not-translate names (with any ending
        `language` attaches), placeholders, digits, and punctuation or symbols remain once those are taken out. Such a
        text may stay as the English."""
        rest = self.mask_names(english, language)
        for placeholder in catalog.placeholders(rest):
            rest = rest.replace(placeholder.raw, " ")
        return not any(character.isalpha() for character in rest)

    def translation_of(self, term, language):
        """The entry `{"text", "check", "note"}` of a term in `language` (or the language without its region), or None."""
        translations = term.get("translations", {})
        code = language.replace("_", "-")
        while code:
            if code in translations:
                return translations[code]
            if "-" not in code:
                return None
            code = code.rsplit("-", 1)[0]
        return None

    def _terms_found(self, english):
        """The terms found in `english` (see term_in), in the glossary's order, whatever languages translate them."""
        if english not in self._found:
            self._found[english] = [term for term in self.terms if self.term_in(term, english)]
        return self._found[english]

    def found_in(self, english, language):
        """The (term, entry) pairs for the terms found in `english` that have a translation in `language` (see term_in)."""
        pairs = ((term, self.translation_of(term, language)) for term in self._terms_found(english))
        return [(term, entry) for term, entry in pairs if entry]

    def terms_in(self, english, language):
        """The terms found in `english` that have a translation in `language`, as dicts for a batch: the term, its
        translation, the note (the term's, then the translation's), and `check` when a native speaker should look first."""
        found = []
        for term, entry in self.found_in(english, language):
            item = {"term": term["term"], "translation": entry["text"]}
            note = " ".join(part for part in (term.get("note"), entry.get("note")) if part)
            if note:
                item["note"] = note
            if entry.get("check"):
                item["check"] = True
            found.append(item)
        return found

    @staticmethod
    def fragments(entry):
        """The pieces of text any one of which shows a translation used the term: the entry's `match` list when it has one
        (stems, for a verb that inflects: "reproduc" for Reproducir), else its `text` and each alternative of it that is
        separated by a slash."""
        return entry.get("match") or [part.strip() for part in entry["text"].split("/")]

    def unused_terms(self, english, translation, language):
        """The terms of `english` whose translation `translation` does not use, as the translated text of each: a
        translation uses a term when it holds one of the entry's fragments (see `fragments`), ignoring case and accents,
        and as a part of a word too (Spanish "marcadores" holds "marcador"). Those are only a warning."""
        found = self.found_in(english, language)
        if not found:
            return []
        folded = _fold(translation)
        return [entry["text"] for _, entry in found
                if not any(_fold_fragment(fragment) in folded for fragment in self.fragments(entry))]
