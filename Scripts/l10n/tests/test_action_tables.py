"""Tests of the lines of the app's actions in Shortcuts and Siri (FR128): how interface_calls.py reads the forms App Intents
takes, which forms the lint allows and where, and the tables that action_tables.py writes for the system.

Every test but the last class's builds a tree of its own; that one reads the app's own actions and catalog."""

from __future__ import annotations

import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from typing import Dict, List

from scan_case import REPO, TreeCase

import action_tables  # noqa: E402
import catalog  # noqa: E402
import interface_calls  # noqa: E402
import pack  # noqa: E402

FILE = "TextMouth/Intents/OpenBookIntent.swift"
# An action in every form a line of it can have, with its phrase for Siri.
ACTION = r'''import AppIntents

struct OpenBookIntent: AppIntent {
    // Translators: Title of an action in Shortcuts.
    static let title = LocalizedStringResource("openBookIntent.title", defaultValue: "Open Book", table: "Intents")
    static var parameterSummary: some ParameterSummary {
        // Translators: An action in Shortcuts, with its book in it. %@: the book.
        Summary("Open \(\.$book)", table: "Intents") // l10n: openBookIntent.summary
    }
}

struct Phrases: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenBookIntent(),
            phrases: [
                // Translators: Said to Siri. %1$@: a book. %2$@: TextMouth.
                "Open \(\.$book) in \(.applicationName)", // l10n: siri.openBook
            ],
            // Translators: Title of an action in Shortcuts.
            shortTitle: LocalizedStringResource("openBookIntent.title", defaultValue: "Open Book", table: "Intents"),
            systemImageName: "book"
        )
    }
}
'''


def actions_of(code: str) -> List[interface_calls.Call]:
    """The lines of an action's source."""
    return interface_calls.find_calls(code, FILE)


class ReadingTests(unittest.TestCase):
    """What a line of an action says, where it is looked up, and by which key."""

    def test_each_form_is_read_with_its_id_english_table_key_and_note(self) -> None:
        self.assertEqual([(call.id, call.english, call.table, call.key()) for call in actions_of(ACTION)], [
            ("openBookIntent.title", "Open Book", "Intents", "openBookIntent.title"),
            ("openBookIntent.summary", "Open %@", "Intents", "Open ${book}"),
            ("siri.openBook", "Open %@ in %@", "AppShortcuts", "Open ${book} in ${applicationName}"),
            ("openBookIntent.title", "Open Book", "Intents", "openBookIntent.title"),
        ])
        self.assertTrue(all(call.note and not call.problems for call in actions_of(ACTION)))

    def test_the_apps_own_call_is_read_beside_them_in_line_order(self) -> None:
        code = ACTION + 'func said() -> String { InterfaceText.line("openBookIntent.said", "Opened.") }\n'
        self.assertEqual([call.table for call in actions_of(code)][-1], interface_calls.TABLE)
        self.assertEqual(len(actions_of(code)), 5)

    def test_the_forms_mean_nothing_in_another_folder(self) -> None:
        self.assertEqual(interface_calls.find_calls(ACTION, "TextMouth/Views/OpenBookIntent.swift"), [])

    def test_a_form_the_build_could_not_serve_is_refused(self) -> None:
        for wrong, right, sentence in (
            (" // l10n: siri.openBook", "", "no `// l10n: <ID>` ends the line"),
            (" // l10n: openBookIntent.summary", "", "no `// l10n: <ID>` ends the line"),
            ('defaultValue: "Open Book", table: "Intents")', 'defaultValue: "Open Book")', "must be followed by `, table:"),
            ('\\(\\.$book)", table: "Intents")', '\\(\\.$book)")', "must be followed by `, table:"),
            ('defaultValue: "Open Book"', 'defaultValue: "Open \\(name)"', "neither can hold a value"),
            ("\\(.applicationName)", "\\(appName)", "holds only `.applicationName` and the action's parameters"),
        ):
            with self.subTest(sentence=sentence, wrong=wrong):
                self.assertIn(wrong, ACTION)
                problems = [problem for call in actions_of(ACTION.replace(wrong, right)) for problem in call.problems]
                self.assertTrue(problems and all(sentence in problem for problem in problems), problems)

    def test_a_translation_may_put_the_placeholders_in_another_order(self) -> None:
        phrase = actions_of(ACTION)[2]
        self.assertEqual(phrase.as_in_table("%2$@: %1$@ öffnen"), "${applicationName}: ${book} öffnen")
        self.assertEqual(phrase.as_in_table("100%% %@, %@"), "100% ${book}, ${applicationName}")
        # A title is looked up by its ID and holds no value, so its text goes in as it is.
        self.assertEqual(actions_of(ACTION)[0].as_in_table("50% off"), "50% off")


class LintTests(TreeCase):
    """Where the lint allows the forms: in the folder of the actions, and nowhere else."""

    def lint_of(self, name: str, code: str) -> str:
        """What the lint says of a tree whose one file, TextMouth/<name>, holds `code`; "" when it passes."""
        self.write(name, code)
        self.assertEqual(self.lint("--rebuild-baseline")[0], 0)
        status, out, _err = self.lint()
        return out if status else ""

    def test_an_action_passes_in_its_folder(self) -> None:
        self.assertEqual(self.lint_of("Intents/OpenBookIntent.swift", ACTION), "")

    def test_the_same_code_is_refused_elsewhere(self) -> None:
        out = self.lint_of("Views/OpenBookIntent.swift", ACTION)
        self.assertIn("OpenBookIntent.swift:5: ", out)
        self.assertIn("reads Apple's tables", out)

    def test_a_sentence_of_the_apps_passes_as_a_value_alone_and_with_words_beside_it_does_not(self) -> None:
        code = 'import AppIntents\nvar text: LocalizedStringResource { "%s" }\n'
        self.assertEqual(self.lint_of("Intents/Refusal.swift", code % r"\(words)"), "")
        self.assertIn("reads Apple's tables", self.lint_of("Intents/Refusal.swift", code % r"Sorry: \(words)"))

    def test_another_form_of_apples_lookup_is_refused_in_the_folder_too(self) -> None:
        for wrong in ('static let title: LocalizedStringResource = "Open Book"', 'static let title = LocalizedStringResource("Open Book")',
                      'static var a: String { String(localized: "Open Book") }', 'var body: some View { Text("Open Book") }'):
            with self.subTest(form=wrong):
                out = self.lint_of("Intents/Wrong.swift", f"import AppIntents\n// Translators: A title.\n{wrong}\n")
                self.assertIn("Wrong.swift:3: ", out)
                self.assertIn("reads Apple's tables", out)

    def test_a_line_with_no_note_is_refused(self) -> None:
        code = ACTION.replace("                // Translators: Said to Siri. %1$@: a book. %2$@: TextMouth.\n", "")
        self.assertIn("missing-note", self.lint_of("Intents/OpenBookIntent.swift", code))


class TableTests(TreeCase):
    """The tables of a small app with the one action, in English and German."""

    STRINGS = {
        "openBookIntent.title": {"en": "Open Book", "de": "Buch öffnen"},
        "openBookIntent.summary": {"en": "Open %@", "de": "%@ öffnen"},
        "siri.openBook": {"en": "Open %1$@ in %2$@", "de": "Öffne in %2$@ %1$@"},
        "other.line": {"en": "Not an action's", "de": "Nicht von einer Aktion"},
    }

    def write_app(self, strings: Dict[str, Dict[str, str]]) -> None:
        """Writes the action and a catalog of `strings`, {ID: {language: text}}."""
        self.write("Intents/OpenBookIntent.swift", ACTION)
        entries = {identifier: {"localizations": {language: {"stringUnit": {"state": "translated", "value": text}}
                                                  for language, text in texts.items()}}
                   for identifier, texts in strings.items()}
        self.write("Localization/Localizable.xcstrings",
                   json.dumps({"sourceLanguage": "en", "strings": entries, "version": "1.0"}, ensure_ascii=False))

    def tables(self, strings: Dict[str, Dict[str, str]]):
        """The tables of an app with this catalog."""
        self.write_app(strings)
        return action_tables.tables_of(action_tables.action_lines(self.root), catalog.Catalog.load(self.root / action_tables.CATALOG))

    def refusals(self, strings: Dict[str, Dict[str, str]]) -> List[str]:
        """What stops an app with this catalog from being built."""
        with self.assertRaises(pack.PackError) as caught:
            self.tables(strings)
        return caught.exception.problems

    def test_each_language_gets_both_tables_with_the_actions_lines_alone(self) -> None:
        self.assertEqual(self.tables(self.STRINGS), {
            ("en", "Intents"): {"openBookIntent.title": "Open Book", "Open ${book}": "Open ${book}"},
            ("de", "Intents"): {"openBookIntent.title": "Buch öffnen", "Open ${book}": "${book} öffnen"},
            ("en", "AppShortcuts"): {"Open ${book} in ${applicationName}": "Open ${book} in ${applicationName}"},
            ("de", "AppShortcuts"): {"Open ${book} in ${applicationName}": "Öffne in ${applicationName} ${book}"},
        })

    def test_a_line_not_translated_yet_goes_in_english(self) -> None:
        strings = {**self.STRINGS, "openBookIntent.title": {"en": "Open Book"}}
        self.assertEqual(self.tables(strings)["de", "Intents"]["openBookIntent.title"], "Open Book")

    def test_a_translation_that_drops_the_apps_name_is_refused(self) -> None:
        found = self.refusals({**self.STRINGS, "siri.openBook": {"en": "Open %1$@ in %2$@", "de": "Öffne %1$@"}})
        self.assertTrue(found and all(problem.startswith("siri.openBook [de]: ") for problem in found), found)

    def test_a_line_the_catalog_lacks_is_refused_with_its_place(self) -> None:
        strings = {identifier: texts for identifier, texts in self.STRINGS.items() if identifier != "siri.openBook"}
        self.assertEqual(self.refusals(strings), [f"{FILE}:18: the catalog has no siri.openBook (run `make l10n-sync`)"])

    def test_the_files_are_written_once_and_then_left_as_they_are(self) -> None:
        self.write_app(self.STRINGS)
        out = self.root / "Resources"
        self.assertEqual(action_tables.write_tables(self.root, out), (4, 4))
        names = sorted(str(path.relative_to(out)) for path in out.rglob("*") if path.is_file())
        self.assertEqual(names, [f"{language}.lproj/{table}.strings" for language in ("de", "en")
                                 for table in ("AppShortcuts", "Intents")])
        self.assertEqual(action_tables.write_tables(self.root, out), (4, 0))
        (out / "de.lproj" / "Intents.strings").write_text("changed by hand", encoding="utf-8")
        self.assertEqual(action_tables.write_tables(self.root, out), (4, 1))


class RepositoryTests(unittest.TestCase):
    """The app's own actions."""

    def test_every_line_is_in_every_languages_table_and_foundation_reads_them(self) -> None:
        lines = action_tables.action_lines(REPO)
        languages = ["en", *catalog.Catalog.load(REPO / action_tables.CATALOG).languages()]
        keys = {table: {line.key() for line in lines if line.table == table} for table in ("Intents", "AppShortcuts")}
        self.assertTrue(all(keys.values()), keys)
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(action_tables.write_tables(REPO, Path(folder)), (2 * len(languages), 2 * len(languages)))
            for language in languages:
                for table, expected in keys.items():
                    path = Path(folder) / f"{language}.lproj" / f"{table}.strings"
                    read = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(path)], capture_output=True, check=True)
                    self.assertEqual(set(json.loads(read.stdout)), expected, path)


if __name__ == "__main__":
    unittest.main()
