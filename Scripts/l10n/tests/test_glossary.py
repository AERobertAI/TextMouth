"""Tests of Scripts/l10n/glossary.py: loading and checking the glossary, finding its names and terms in a text, and the
`check` command's warnings about a translation that does not use a term.

Run with: python3 -I -B -m unittest discover -s Scripts/l10n/tests

Every test uses glossaries it writes in a temporary folder; the repository's own glossary is tested in test_glossary_file.py.
"""
import json
import sys
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))
import catalog  # noqa: E402  (imported by path, after sys.path is set)
import glossary  # noqa: E402
import translate  # noqa: E402
import test_l10n as base  # noqa: E402  (its helpers: entry, unit)
import test_translate as shared  # noqa: E402  (its CatalogCase and run)


def make(names=("TextMouth", "VoiceOver", "EPUB"), **terms):
    """A Glossary with `names` and the Spanish `terms` ({English term: Spanish text})."""
    return glossary.Glossary(names, [{"term": term, "translations": {"es": {"text": text}}} for term, text in terms.items()])


class MatchingTests(unittest.TestCase):
    """Finding the glossary's names and terms in a text."""

    def test_a_name_is_found_as_a_word_with_its_case_and_a_plural_s(self):
        glossary_ = make()
        self.assertEqual(glossary_.names_in("Open the EPUBs in TextMouth's library"), ["TextMouth", "EPUB"])
        self.assertEqual(glossary_.names_in("textmouth and VoiceOverX and MyEPUB"), [], "case counts, and so do word edges")

    def test_the_names_a_translation_lost_are_listed(self):
        glossary_ = make()
        self.assertEqual(glossary_.missing_names("Use VoiceOver in TextMouth", "Usa VoiceOver en la aplicación"), ["TextMouth"])
        self.assertEqual(glossary_.missing_names("Use VoiceOver", "Usa VoiceOver"), [])

    def test_a_name_with_a_japanese_chinese_or_korean_particle_against_it_is_kept(self):
        """Those scripts write the next word or particle straight against a name; a Latin or Cyrillic letter still joins."""
        glossary_ = make()
        english = "TextMouth reads EPUB with VoiceOver"
        for translation in ("TextMouthはVoiceOverでEPUBを読みます", "TextMouth가 VoiceOver로 EPUB를 읽습니다",
                            "TextMouth通过VoiceOver读取EPUB", "ｔ：TextMouthは、VoiceOverとEPUB。"):
            self.assertEqual(glossary_.missing_names(english, translation), [], translation)
        self.assertEqual(glossary_.missing_names(english, "TextMouthy читает EPUBа с VoiceOver"), ["TextMouth", "EPUB"])
        self.assertEqual(glossary_.names_in("この TextMouthの本とEPUBファイル"), ["TextMouth", "EPUB"])
        self.assertEqual(glossary_.names_in("MyTextMouth와 EPUBs"), ["EPUB"], "a Latin letter before a name still joins")

    def test_a_text_of_names_numbers_and_placeholders_has_nothing_to_translate(self):
        glossary_ = make()
        for text in ("TextMouth", "%lld", "%1$@ %2$lld", "EPUB 3", "…", "TextMouth 2.0", "%@ / %@"):
            self.assertTrue(glossary_.nothing_to_translate(text), text)
        for text in ("Play", "Open TextMouth", "%lld books"):
            self.assertFalse(glossary_.nothing_to_translate(text), text)

    def test_a_term_is_found_in_any_case_with_a_plural_s_and_only_as_a_word(self):
        glossary_ = make(Bookmark="Marcador", Voice="Voz")
        self.assertEqual([item["term"] for item in glossary_.terms_in("Your BOOKMARKS and a Voice", "es")], ["Bookmark", "Voice"])
        self.assertEqual(glossary_.terms_in("VoiceOver, bookmarked, Audiobook", "es"), [], "a part of a longer word is not the term")

    def test_a_term_without_a_translation_in_the_language_is_left_out(self):
        self.assertEqual(make(Voice="Voz").terms_in("A voice", "fr"), [])

    def test_a_region_uses_the_terms_of_its_language(self):
        self.assertEqual(make(Voice="Voz").terms_in("A voice", "es-419")[0]["translation"], "Voz")

    def test_the_note_and_the_check_flag_come_with_the_term(self):
        glossary_ = glossary.Glossary([], [{"term": "Feed", "note": "A podcast feed", "translations": {
            "es": {"text": "Canal", "note": "Apple uses Canal", "check": True}}}])
        self.assertEqual(glossary_.terms_in("Feed", "es"), [{"term": "Feed", "translation": "Canal",
                                                             "note": "A podcast feed Apple uses Canal", "check": True}])

    def test_a_translation_uses_a_term_when_it_holds_the_text_ignoring_case_accents_and_inflection(self):
        glossary_ = make(Bookmark="Marcador", Index="Índice")
        self.assertEqual(glossary_.unused_terms("Bookmarks", "Mis marcadores", "es"), [])
        self.assertEqual(glossary_.unused_terms("Index", "indice general", "es"), [])
        self.assertEqual(glossary_.unused_terms("Bookmark and Index", "Favorito e Índice", "es"), ["Marcador"])

    def test_a_match_list_and_slash_alternatives_say_what_counts_as_using_a_term(self):
        glossary_ = glossary.Glossary([], [
            {"term": "Play", "translations": {"es": {"text": "Reproducir", "match": ["reproduc"]}}},
            {"term": "Export", "translations": {"es": {"text": "Exportar / exportación"}}}])
        self.assertEqual(glossary_.unused_terms("Plays the book", "Reproduce el libro", "es"), [])
        self.assertEqual(glossary_.unused_terms("Plays the book", "Lee el libro", "es"), ["Reproducir"])
        self.assertEqual(glossary_.unused_terms("Export", "La exportación", "es"), [])
        self.assertEqual(glossary_.unused_terms("Export", "Sacar", "es"), ["Exportar / exportación"])


class LoadingTests(shared.CatalogCase):
    """Reading the glossary file."""

    def write(self, data, name="glossary.json"):
        """Writes `data` as a glossary file in the temporary folder; returns its path."""
        path = self.folder / name
        path.write_text(data if isinstance(data, str) else json.dumps(data), encoding="utf-8")
        return path

    def test_a_missing_file_is_an_empty_glossary(self):
        loaded = glossary.Glossary.load(self.folder / "absent.json")
        self.assertEqual((loaded.names, loaded.terms), ([], []))

    def test_a_good_file_is_loaded(self):
        loaded = glossary.Glossary.load(self.write({"doNotTranslate": ["A"], "terms": [{"term": "B", "translations": {"es": {"text": "C"}}}]}))
        self.assertEqual(loaded.names, ["A"])
        self.assertEqual(loaded.terms[0]["term"], "B")

    def test_a_file_that_is_not_json_is_an_error_naming_the_file(self):
        with self.assertRaisesRegex(glossary.GlossaryError, "glossary.json"):
            glossary.Glossary.load(self.write("{"))

    def test_each_malformation_is_reported(self):
        cases = {
            "a name that is not text": {"doNotTranslate": [""]},
            "a term without text": {"terms": [{"translations": {}}]},
            "a term listed twice": {"terms": [{"term": "A"}, {"term": "A"}]},
            "a translation without its text": {"terms": [{"term": "A", "translations": {"es": {"check": True}}}]},
            "a check that is not true or false": {"terms": [{"term": "A", "translations": {"es": {"text": "B", "check": "yes"}}}]},
            "a match that is not a list of text": {"terms": [{"term": "A", "translations": {"es": {"text": "B", "match": "b"}}}]},
            "translations that are not an object": {"terms": [{"term": "A", "translations": ["es"]}]},
        }
        for label, data in cases.items():
            with self.subTest(label):
                with self.assertRaises(glossary.GlossaryError):
                    glossary.Glossary.load(self.write(data))


class OrdinaryWordTests(unittest.TestCase):
    """A term that is also an everyday word is found only as a whole label or a title-case phrase; a name hides what is in it."""

    def terms(self, text):
        """The terms found in `text`, with Close and Open ordinary and Window and Library not."""
        glossary_ = glossary.Glossary(["Windows", "TextMouth"], [
            {"term": "Close", "ordinary": True, "translations": {"es": {"text": "Cerrar"}}},
            {"term": "Open", "ordinary": True, "translations": {"es": {"text": "Abrir"}}},
            {"term": "Done", "ordinary": True, "translations": {"es": {"text": "Hecho"}}},
            {"term": "Window", "translations": {"es": {"text": "Ventana"}}},
            {"term": "Library", "translations": {"es": {"text": "Biblioteca"}}}])
        return [item["term"] for item in glossary_.terms_in(text, "es")]

    def test_close_to_the_end_is_not_a_use_of_close(self):
        for text in ("close to the end", "Close to the end", "Open the book", "I am done", "Almost done reading"):
            self.assertEqual(self.terms(text), [], text)

    def test_a_whole_label_is_a_use_in_any_case_with_an_ellipsis_or_a_colon(self):
        for text in ("Close", "close", "Open...", "Open\u2026", "Done:", "Open?"):
            self.assertEqual(len(self.terms(text)), 1, text)

    def test_a_title_case_phrase_is_a_use(self):
        self.assertEqual(self.terms("Close Window"), ["Close", "Window"])
        self.assertEqual(self.terms("Open %@ in TextMouth"), ["Open"])
        self.assertEqual(self.terms("Open Without the Library"), ["Open", "Library"], "small words stay in lower case")

    def test_a_noun_is_found_in_a_sentence(self):
        self.assertEqual(self.terms("Your library has a window"), ["Window", "Library"])

    def test_a_term_is_never_found_inside_a_do_not_translate_name(self):
        self.assertEqual(self.terms("Windows-1252 (Western)"), [], "the name Windows, not the term Window")
        self.assertEqual(self.terms("Close Windows-1252"), ["Close"])
        self.assertEqual(self.terms("Window"), ["Window"], "the term alone is still the term")

    def test_masking_is_the_same_as_masking_each_name_in_turn_and_is_kept(self):
        """mask_names passes over a name the text lacks and remembers each answer (`check` masks one English once for each
        term it looks for); the text it gives is the one masking every name in turn gives."""
        glossary_ = glossary.Glossary(["TextMouth", "Windows", "EPUBs", "EPUB"], [])
        for text in ("Open EPUBs in TextMouth", "Windows-1252 (Western) EPUB", "textmouth", "", "EPUBEPUB TextMouths"):
            expected = text
            for name in glossary_.names:
                expected = glossary._word_pattern(name).sub(" ", expected)
            self.assertEqual(glossary_.mask_names(text), expected, text)
            self.assertIs(glossary_.mask_names(text), glossary_.mask_names(text), "the answer is kept")

    def test_one_english_is_searched_once_for_all_its_languages(self):
        """found_in looks for each term in an English text once, however many languages ask (`check` asks for all of them),
        and each language still gets the terms it translates, and only those, in the glossary's order."""
        entries = [
            {"term": "Library", "translations": {"es": {"text": "Biblioteca"}, "fr": {"text": "Bibliothèque"}}},
            {"term": "Bookmark", "translations": {"es": {"text": "Marcador"}}},
            {"term": "Chapter", "translations": {"es": {"text": "Capítulo"}, "fr": {"text": "Chapitre"}}},
        ]
        glossary_ = glossary.Glossary([], entries)
        with mock.patch.object(glossary_, "term_in", wraps=glossary_.term_in) as searched:
            found = {language: [(term["term"], entry["text"]) for term, entry in
                                glossary_.found_in("A bookmark in the library", language)]
                     for language in ("es", "fr", "es-419", "de")}
        self.assertEqual(found, {
            "es": [("Library", "Biblioteca"), ("Bookmark", "Marcador")],
            "fr": [("Library", "Bibliothèque")],
            "es-419": [("Library", "Biblioteca"), ("Bookmark", "Marcador")],
            "de": [],
        })
        self.assertEqual(searched.call_count, len(entries))

    def test_names_in_caches_by_english_and_whole_word_helpers_match_word_pattern(self):
        """missing_names searches one English text's names once across all languages, and the fast whole-word helpers
        agree with _word_pattern on boundaries, plural s, CJK neighbors, and overlapping multi-word terms."""
        gl = glossary.Glossary(["TextMouth", "EPUB"], [])
        with mock.patch.object(glossary, "_has_whole_word", wraps=glossary._has_whole_word) as searched:
            for language in ("es", "fr", "de", "ja"):
                self.assertEqual(gl.missing_names("Open EPUB in TextMouth", "EPUB TextMouth", language), [])
        # 2 names searched once for English, plus 2 whole-word checks per language in missing_names.
        self.assertEqual(searched.call_count, 2 + 4 * 2)
        cached = gl.names_in("Open EPUB in TextMouth")
        cached.append("mutated")
        self.assertEqual(gl.names_in("Open EPUB in TextMouth"), ["TextMouth", "EPUB"])
        for word, text in (
            ("a a", "xa a a"), ("Mac", "Macs"), ("Mac", "Macsa"), ("Mac", "Macは"),
            ("EPUB", "EPUBEPUB"), ("Window", "Windows-1252"),
        ):
            self.assertEqual(glossary._has_whole_word(word, text), bool(glossary._word_pattern(word).search(text)), (word, text))
            self.assertEqual(glossary._has_whole_word_icase(word, text),
                             bool(glossary._word_pattern(word, glossary.re.IGNORECASE).search(text)), (word, text))
            self.assertEqual(glossary._sub_whole_word(word, " ", text), glossary._word_pattern(word).sub(" ", text), (word, text))

    def test_title_case_and_whole_labels(self):
        self.assertTrue(glossary.is_title_case("Open Recent"))
        self.assertTrue(glossary.is_title_case("Open %lld in TextMouth"))
        self.assertFalse(glossary.is_title_case("Open the book"))
        self.assertFalse(glossary.is_title_case("%lld"), "nothing to judge")
        self.assertTrue(glossary.is_whole_label(" Close... ", "Close"))
        self.assertFalse(glossary.is_whole_label("Close it", "Close"))

    def test_ordinary_must_be_true_or_false(self):
        bad = glossary.Glossary([], [{"term": "A", "ordinary": "yes", "translations": {"es": {"text": "B"}}}])
        self.assertEqual(bad.problems(), ["the term 'A': `ordinary` must be true or false"])


class SharedTranslationTests(unittest.TestCase):
    """Two terms with one translation are a warning of the glossary."""

    def test_two_terms_that_share_a_translation_are_a_warning(self):
        warnings = make(Index="Índice", **{"Table of Contents": "indice"}).warnings()
        self.assertEqual(warnings, ["in es the terms 'Index' and 'Table of Contents' share the translation 'Índice'"])

    def test_distinct_translations_have_no_warning_and_a_malformed_glossary_is_not_made_valid_by_it(self):
        self.assertEqual(make(Index="Índice de búsqueda", **{"Table of Contents": "Índice"}).warnings(), [])
        self.assertEqual(make(Index="Índice", **{"Table of Contents": "Índice"}).problems(), [], "a warning, not a problem")


class CheckWarningTests(shared.CatalogCase):
    """`check` warns when a translation does not use the glossary's term, and fails on a malformed glossary."""

    def setUp(self):
        super().setUp()
        self.make({"Open the Library": base.entry("A menu item", es=base.unit("Abrir la lista")),
                   "Close the Library": base.entry("A menu item", es=base.unit("Cerrar la Biblioteca")),
                   "Pending Library": base.entry("A menu item", es=base.unit("Biblioteca pendiente", "new"))})
        self.glossary = self.folder / "glossary.json"
        self.glossary.write_text(json.dumps({"terms": [{"term": "Library", "translations": {"es": {"text": "Biblioteca"}}}]}),
                                 encoding="utf-8")
        self.config = self.folder / "config.json"
        self.config.write_text(json.dumps({"languages": []}), encoding="utf-8")

    def check(self, *extra):
        """Runs `check` on the fixtures; returns (status, standard output)."""
        status, out, _ = shared.run("check", "--catalog", str(self.path), "--config", str(self.config),
                                    "--glossary", str(self.glossary), *extra)
        return status, out

    def test_a_translation_that_does_not_use_the_term_is_a_warning_and_not_a_failure(self):
        status, out = self.check()
        self.assertEqual(status, 0, out)
        self.assertIn('check: warning: es "Open the Library": does not use the glossary\'s "Biblioteca"', out)
        self.assertNotIn("Close the Library\": does not use", out)
        self.assertIn("1 warning (the glossary's terms and the number formats; not failures)", out)

    def test_a_number_printed_with_other_digits_is_a_warning_beside_the_packs_own_refusal_of_the_specifier(self):
        # `%.1f` is no specifier the pack allows (FR39), so check also fails; the precision warning is still given.
        cat = self.load()
        cat.strings["%.1f seconds"] = base.entry("A duration", en=base.unit("%.1f seconds"), es=base.unit("%.3f segundos"))
        cat.strings["%.2f minutes"] = base.entry("A duration", en=base.unit("%.2f minutes"), es=base.unit("%.2f minutos"))
        cat.save()
        status, out = self.check()
        self.assertEqual(status, 1, out)
        self.assertIn('check: en "%.1f seconds": the specifier %.1f is not one the pack allows', out)
        self.assertIn("check: warning: es \"%.1f seconds\": placeholder 1 prints 3 digits where the English's prints 1", out)
        self.assertNotIn('"%.2f minutes": placeholder', out)

    def test_an_unfinished_translation_is_not_warned_about(self):
        self.assertNotIn("Pending Library", self.check()[1])

    def test_a_malformed_glossary_is_a_problem(self):
        self.glossary.write_text("{", encoding="utf-8")
        status, out = self.check()
        self.assertEqual(status, 1)
        self.assertIn("glossary.json", out)

    def test_a_translation_that_drops_a_name_is_a_warning(self):
        """`apply` refuses a lost name; a hand edit can still drop one, and `check` says so."""
        cat = self.load()
        cat.strings["Open in TextMouth"] = base.entry("A menu item", en=base.unit("Open in TextMouth"), es=base.unit("Abrir en la aplicación"))
        cat.save()
        self.glossary.write_text(json.dumps({"doNotTranslate": ["TextMouth"], "terms": []}), encoding="utf-8")
        status, out = self.check()
        self.assertEqual(status, 0, out)
        self.assertIn('check: warning: es "Open in TextMouth": drops the name TextMouth, which is never translated', out)

    def test_two_terms_with_one_translation_are_a_warning_of_check(self):
        self.glossary.write_text(json.dumps({"terms": [
            {"term": "Index", "translations": {"es": {"text": "Índice"}}},
            {"term": "Table of Contents", "translations": {"es": {"text": "Índice"}}}]}), encoding="utf-8")
        status, out = self.check()
        self.assertEqual(status, 0, out)
        self.assertIn("share the translation 'Índice'", out)

    def test_the_warnings_are_in_the_json(self):
        _, out = self.check("--json")
        self.assertEqual(len(json.loads(out)["warnings"]), 1)

    def test_apply_and_check_accept_inflected_names_and_refuse_macintosh_or_english_endings(self):
        cat = self.load()
        cat.strings["onMac"] = base.entry("A label", en=base.unit("On this Mac"))
        cat.strings["onMacPlural"] = {
            "comment": "A count",
            "localizations": {"en": {"variations": {"plural": {
                "one": base.unit("%lld book on this Mac"), "other": base.unit("%lld books on this Mac")}}}},
        }
        cat.save()
        self.glossary.write_text(json.dumps({"doNotTranslate": ["Mac", "EPUB"], "terms": []}), encoding="utf-8")

        # Polish inflected form is accepted by apply (plain and plural) and passes check with no missing-name warning.
        pl_batch = self.folder / "pl.json"
        pl_batch.write_text(json.dumps({
            "language": "pl",
            "items": [
                {"key": "onMac", "translation": "Na tym Macu"},
                {"key": "onMacPlural", "translation": {
                    "one": "%lld książka na tym Macu", "few": "%lld książki na tym Macu",
                    "many": "%lld książek na tym Macu", "other": "%lld książki na tym Macu"}},
            ],
        }), encoding="utf-8")
        status, out, _ = shared.run("apply", str(pl_batch), "--catalog", str(self.path), "--glossary", str(self.glossary))
        self.assertEqual(status, 0, out)

        # Swedish inflected form is accepted too.
        sv_batch = self.folder / "sv.json"
        sv_batch.write_text(json.dumps({"language": "sv", "items": [{"key": "onMac", "translation": "På Macen"}]}),
                            encoding="utf-8")
        status, out, _ = shared.run("apply", str(sv_batch), "--catalog", str(self.path), "--glossary", str(self.glossary))
        self.assertEqual(status, 0, out)

        # Check reports no dropped-name warning for either inflected translation.
        status, out = self.check()
        self.assertEqual(status, 0, out)
        self.assertNotIn("drops the name Mac", out)

        # "Macintosh" is still refused in Polish, and "Macu" is still refused in Spanish.
        bad_pl = self.folder / "bad-pl.json"
        bad_pl.write_text(json.dumps({"language": "pl", "items": [{"key": "onMac", "translation": "Na tym Macintosh"}]}),
                          encoding="utf-8")
        status, out, _ = shared.run("apply", str(bad_pl), "--catalog", str(self.path), "--glossary", str(self.glossary))
        self.assertEqual(status, 1, out)
        self.assertIn("lost the name Mac", out)

        bad_es = self.folder / "bad-es.json"
        bad_es.write_text(json.dumps({"language": "es", "items": [{"key": "onMac", "translation": "En este Macu"}]}),
                          encoding="utf-8")
        status, out, _ = shared.run("apply", str(bad_es), "--catalog", str(self.path), "--glossary", str(self.glossary))
        self.assertEqual(status, 1, out)
        self.assertIn("lost the name Mac", out)

        # A hand-edited "Macintosh" in Polish still triggers check's dropped-name warning.
        cat = self.load()
        cat.strings["onMac"]["localizations"]["pl"] = base.unit("Na tym Macintosh")
        cat.save()
        status, out = self.check()
        self.assertEqual(status, 0, out)
        self.assertIn('pl "onMac": drops the name Mac', out)


class NameEndingTests(unittest.TestCase):
    """Per-language inflectional endings on do-not-translate names (TL21)."""

    # The 25 languages shipped in TextMouth's String Catalog.
    CATALOG_LANGUAGES = (
        "ar", "bn", "de", "en", "es", "fa", "fr", "he", "hi", "id", "it", "ja", "ko",
        "nl", "pl", "pt-BR", "ru", "sv", "th", "tr", "uk", "ur", "vi", "zh-Hans", "zh-Hant",
    )

    def make_glossary(self):
        return glossary.Glossary(["Mac", "TextMouth", "VoiceOver", "EPUB", "iPhone", "JSON", "Windows"], [])

    def test_every_inflecting_catalog_language_accepts_real_endings_and_english_refuses_them(self):
        """Every inflecting language among the catalog's 25 accepts its real endings in all four name checks; English
        refuses those exact same direct forms (and leaves joined endings unmasked)."""
        # Direct endings (refused in English in all four checks) and joined endings (masked whole only in the language).
        direct_cases = {
            "bn": ("Mac", "Macএ"),
            "pl": ("Mac", "Macu"),
            "ru": ("EPUB", "EPUBа"),
            "sv": ("Mac", "Macen"),
            "tr": ("Mac", "Macler"),
            "uk": ("Mac", "Macі"),
        }
        joined_cases = {
            "bn": ("Mac", "Mac-এ"),
            "pl": ("JSON", "JSON-em"),
            "ru": ("Mac", "Mac-а"),
            "sv": ("EPUB", "EPUB:erna"),
            "tr": ("Mac", "Mac'te"),
            "uk": ("EPUB", "EPUB-ів"),
        }
        inflecting_in_catalog = sorted(
            language for language in self.CATALOG_LANGUAGES if catalog.name_ending_pattern(language)
        )
        self.assertEqual(inflecting_in_catalog, sorted(direct_cases))

        gl = self.make_glossary()
        for language, (name, form) in direct_cases.items():
            with self.subTest(language=language, form=form):
                # Accepted across all four name checks in the inflecting language.
                self.assertEqual(gl.names_in(form, language), [name])
                self.assertEqual(gl.missing_names(name, form, language), [])
                self.assertEqual(gl.mask_names(form, language), " ")
                self.assertTrue(gl.nothing_to_translate(form, language))
                # Refused in English and with no language given.
                for strict in ("en", None):
                    self.assertEqual(gl.names_in(form, strict), [])
                    self.assertEqual(gl.missing_names(name, form, strict), [name])
                    self.assertEqual(gl.mask_names(form, strict), form)
                    self.assertFalse(gl.nothing_to_translate(form, strict))

        for language, (name, form) in joined_cases.items():
            with self.subTest(language=language, joined=form):
                self.assertEqual(gl.names_in(form, language), [name])
                self.assertEqual(gl.missing_names(name, form, language), [])
                self.assertEqual(gl.mask_names(form, language), " ")
                self.assertTrue(gl.nothing_to_translate(form, language))
                # In English, the ending after the joiner is not swallowed.
                self.assertNotEqual(gl.mask_names(form, "en"), " ")
                self.assertFalse(gl.nothing_to_translate(form, "en"))

    def test_other_inflecting_languages_in_the_table_accept_direct_hyphen_and_colon_endings(self):
        gl = self.make_glossary()
        cases = (
            ("cs", "Mac", "Macu", "EPUB", "EPUB-u"),
            ("da", "Mac", "Macen", "Mac", "Mac-en"),
            ("et", "Mac", "Macis", "EPUB", "EPUB-is"),
            ("fi", "Mac", "Macissa", "EPUB", "EPUB:ia"),
            ("hu", "Mac", "Macen", "iPhone", "iPhone-on"),
            ("nb", "Mac", "Macen", "EPUB", "EPUB-en"),
            ("nn", "Mac", "Macer", "EPUB", "EPUB-en"),
            ("no", "Mac", "Macen", "EPUB", "EPUB-en"),
            ("ro", "Mac", "Macul", "Mac", "Mac-ul"),
            ("sk", "Mac", "Macom", "EPUB", "EPUB-u"),
        )
        for language, name, direct, jname, joined in cases:
            with self.subTest(language=language):
                self.assertEqual(gl.names_in(direct, language), [name])
                self.assertEqual(gl.missing_names(name, direct, language), [])
                self.assertEqual(gl.mask_names(direct, language), " ")
                self.assertTrue(gl.nothing_to_translate(direct, language))
                self.assertEqual(gl.missing_names(name, direct, "en"), [name])
                self.assertEqual(gl.mask_names(joined, language), " ")
                self.assertTrue(gl.nothing_to_translate(joined, language))
        # Region codes fall back to their base language.
        self.assertEqual(gl.missing_names("Mac", "Macu", "pl-PL"), [])
        self.assertEqual(gl.missing_names("Mac", "Macissa", "fi-FI"), [])
        self.assertEqual(gl.missing_names("Mac", "Macen", "sv_SE"), [])

    def test_non_inflecting_languages_and_wrong_edges_or_case_stay_refused(self):
        gl = self.make_glossary()
        non_inflecting = [lang for lang in self.CATALOG_LANGUAGES if not catalog.name_ending_pattern(lang)]
        for language in non_inflecting:
            with self.subTest(language=language):
                self.assertEqual(gl.missing_names("Mac", "Macu", language), ["Mac"])
                self.assertEqual(gl.missing_names("Mac", "Macen", language), ["Mac"])
                self.assertEqual(gl.missing_names("Mac", "Macissa", language), ["Mac"])
        # A letter before the name or wrong case on the name still fails even in inflecting languages.
        self.assertEqual(gl.missing_names("Mac", "MyMacu", "pl"), ["Mac"])
        self.assertEqual(gl.missing_names("Mac", "macu", "pl"), ["Mac"])
        self.assertEqual(gl.missing_names("Mac", "MyMacen", "sv"), ["Mac"])
        # A hyphenated compound in Swedish keeps the second word intact.
        self.assertEqual(gl.mask_names("Mac-datorn", "sv"), " -datorn")
        self.assertFalse(gl.nothing_to_translate("Mac-datorn", "sv"))

    def test_polish_takes_apples_two_forms_that_change_a_names_last_letter(self):
        """Apple's Polish writes "na iPhonie" (the silent final e of iPhone drops before the locative -ie) and "z Makiem"
        (the c of Mac, read as k, is written k before the instrumental -iem). Polish takes both, through apply's and
        check's own call; English, Spanish, and the inflecting languages without that spelling still refuse them, and
        only a name ending in those letters changes, and only into that ending."""
        gl = self.make_glossary()
        for name, english, polish in (("iPhone", "On iPhone", "Na iPhonie"), ("Mac", "With a Mac", "Z Makiem")):
            with self.subTest(polish=polish):
                self.assertEqual(gl.missing_names(english, polish, "pl"), [])
                self.assertEqual(gl.missing_names(english, polish, "pl-PL"), [])
                self.assertEqual(translate.text_problems(gl, english, polish, False, language="pl")[0], [])
                self.assertEqual(gl.names_in(polish, "pl"), [name])
                self.assertEqual(gl.mask_names(polish, "pl"), polish.split()[0] + "  ", "the form is masked whole")
                for other in (None, "en", "es", "sv", "fi", "cs"):
                    self.assertEqual(gl.missing_names(english, polish, other), [name], other)
        for name, refused in (("iPhone", "na iPhonu"), ("iPhone", "na iPhoniem"), ("Mac", "z Makami"), ("Mac", "z Mak"),
                              ("Mac", "z Maciekiem"), ("EPUB", "w EPUie"), ("VoiceOver", "z VoiceOviem"),
                              ("Mac", "na Macintoshu")):
            with self.subTest(refused=refused):
                self.assertEqual(gl.missing_names(name, refused, "pl"), [name])

    def test_czech_and_slovak_drop_a_silent_final_e_before_their_endings(self):
        """Apple's Czech writes "na iPhonu", "s iPhonem", and "iPhonů", and its Slovak "modely iPhonu" and "s iPhonom": the
        silent final e drops before each of the language's endings ("s Applem" too). Polish, which keeps the e
        ("iPhone’a"), and English still refuse those forms."""
        gl = glossary.Glossary(["iPhone", "Apple"], [])
        for language, name, form in (("cs", "iPhone", "na iPhonu"), ("cs", "iPhone", "s iPhonem"),
                                     ("cs", "iPhone", "modely iPhonů"), ("cs", "iPhone", "iPhony"), ("cs", "Apple", "s Applem"),
                                     ("sk", "iPhone", "modely iPhonu"), ("sk", "iPhone", "s iPhonom")):
            with self.subTest(language=language, form=form):
                self.assertEqual(gl.missing_names(name, form, language), [])
                self.assertEqual(gl.missing_names(name, form, language + "-" + language.upper()), [])
                for other in ("pl", "en", None):
                    self.assertEqual(gl.missing_names(name, form, other), [name], other)
        self.assertEqual(gl.missing_names("iPhone", "iPhonx", "cs"), ["iPhone"], "only a Czech ending takes the e's place")
        self.assertEqual(gl.missing_names("iPhone", "s iPhonů", "sk"), ["iPhone"], "Slovak has its own endings")

    def test_swedish_takes_the_plural_r_of_a_name_ending_in_a_vowel(self):
        """Swedish writes the plural of a name ending in a vowel with -r ("iPhoner", "iPhonerna"), as "Macar" and
        "Macarna" take -ar; English still refuses them."""
        gl = self.make_glossary()
        for name, form in (("iPhone", "iPhoner"), ("iPhone", "iPhonerna"), ("iPhone", "iPhonernas"), ("Mac", "Macarna")):
            with self.subTest(form=form):
                self.assertEqual(gl.missing_names(name, form, "sv"), [])
                self.assertEqual(gl.missing_names(name, form, "en"), [name])

    def test_turkish_writes_a_case_ending_after_an_apostrophe_and_the_plural_straight_on(self):
        """TDK's rule: a case or possessive ending on a name follows an apostrophe ("Mac'te", "TextMouth'u"), and the
        plural and what follows it are written straight on ("Macler", "Maclerde"). A case ending written straight on
        ("Macte", "TextMouthu") stays refused, and so does the Turkish word "Macun"."""
        gl = self.make_glossary()
        for name, form in (("Mac", "Mac'te"), ("Mac", "Mac’te"), ("TextMouth", "TextMouth'u"), ("Mac", "Macler"),
                           ("Mac", "Maclerde")):
            with self.subTest(accepted=form):
                self.assertEqual(gl.missing_names(name, form, "tr"), [])
        for name, form in (("Mac", "Macte"), ("TextMouth", "TextMouthu"), ("Mac", "Macun"), ("iPhone", "iPhoneda")):
            with self.subTest(refused=form):
                self.assertEqual(gl.missing_names(name, form, "tr"), [name])

    def test_macintosh_and_other_prefix_sharing_words_are_refused_in_every_language(self):
        gl = self.make_glossary()
        languages = [None] + sorted(catalog.PLURAL_CATEGORIES)
        for language in languages:
            with self.subTest(language=language):
                for other_word in ("Macintosh", "Macbook", "MacOS"):
                    self.assertEqual(gl.missing_names("On this Mac", other_word, language), ["Mac"], other_word)
                    self.assertEqual(gl.names_in(other_word, language), [], other_word)
                    self.assertEqual(gl.mask_names(other_word, language), other_word, other_word)
                    self.assertFalse(gl.nothing_to_translate(other_word, language), other_word)
                self.assertEqual(gl.missing_names("VoiceOver", "VoiceOverX", language), ["VoiceOver"])

    def test_a_term_inside_a_name_with_an_ending_is_never_matched_as_a_term(self):
        gl = glossary.Glossary(
            ["Windows", "Apple Book"],
            [
                {"term": "Window", "translations": {"pl": {"text": "Okno"}, "sv": {"text": "Fönster"}}},
                {"term": "Apple", "translations": {"pl": {"text": "Apple"}, "sv": {"text": "Apple"}}},
                {"term": "Book", "translations": {"pl": {"text": "Książka"}, "sv": {"text": "Bok"}}},
            ],
        )
        window, apple, book = gl.terms
        for language, win_form, book_form in (
            ("pl", "Windowsa", "Apple Booku"),
            ("pl", "Windows-ie", "Apple Book-u"),
            ("sv", "Windowsen", "Apple Booken"),
            ("fi", "Windowsissa", "Apple Bookissa"),
            ("fi", "Windows:ssa", "Apple Book:ssa"),
            ("hu", "Windowsban", "Apple Bookban"),
            ("cs", "Windowsu", "Apple Booku"),
            ("tr", "Windows'ta", "Apple Book'ta"),
            ("bn", "Windows-এ", "Apple Book-এ"),
        ):
            with self.subTest(language=language, win=win_form, book=book_form):
                self.assertEqual(gl.mask_names(win_form, language), " ")
                self.assertEqual(gl.mask_names(book_form, language), " ")
                self.assertFalse(gl.term_in(window, win_form, language))
                self.assertFalse(gl.term_in(apple, book_form, language))
                self.assertFalse(gl.term_in(book, book_form, language))
        # Masking caches separately per language rule so a strict lookup never poisons an inflecting one.
        self.assertEqual(gl.mask_names("Apple Booku", "en"), "Apple Booku")
        self.assertEqual(gl.mask_names("Apple Booku", "pl"), " ")


if __name__ == "__main__":
    unittest.main()
