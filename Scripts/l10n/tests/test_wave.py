"""Exercise wave.py through its command line in disposable repositories only."""
import json
import subprocess
import sys
import unittest
from pathlib import Path

from git_case import GitCase, HAS_GIT

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import catalog
import ids
import translate

WAVE = HERE.parent / "wave.py"
TRAILER = "Reviewer: Translation team"
GLOSSARY = "Scripts/l10n/glossary.json"


def plain(text, state="translated"):
    """Build a localization as the catalog writer does."""
    return translate.plain_localization(text, state)


def read(path):
    """Read JSON from one of the scratch files."""
    return json.loads(path.read_text(encoding="utf-8"))


class WaveCase(GitCase):
    """Build a tiny bilingual catalog and make changes only on throwaway branches."""

    def setUp(self):
        """Keep the real catalog, glossary, branch and git configuration out of the tests."""
        super().setUp()
        self.path = self.repo / ids.CATALOG_PATH
        self.path.parent.mkdir(parents=True)
        self.cat = catalog.Catalog.empty()
        self.cat.strings.update({
            "book.open": {"comment": "Button", "localizations": {"en": plain("Open"), "de": plain("Öffnen")}},
            "book.close": {"localizations": {"en": plain("Close")}},
            "book.count": {"localizations": {"en": translate.plural_localization(
                {"one": "%lld book", "other": "%lld books"}, "translated")}},
        })
        self.cat.save(self.path)
        self.glossary = self.write(GLOSSARY, {"terms": [{"term": "Book", "translations": {"de": {"text": "Buch"}}}]})
        self.save("Base", ids.CATALOG_PATH, GLOSSARY)
        self.git("switch", "-q", "-c", "integration")
        self.keys = self.write("one.json", ["book.open"])

    def write(self, name, data):
        """Write a fixture relative to the scratch repository."""
        return self.put(name, json.dumps(data, ensure_ascii=False))

    def save(self, message, *paths):
        """Commit only the files the test names."""
        self.git("add", "--", *paths)
        self.git("commit", "-q", "-m", message)

    def translator(self, name, values, extra=None):
        """Branch at the base, commit the given localizations and return to integration."""
        self.branch_from_main(name)
        cat = catalog.Catalog.load(self.path)
        for key, languages in values.items():
            cat.strings[key]["localizations"].update(languages)
        cat.save()
        if extra:
            self.put(extra, "unrelated")
        self.save(name, ids.CATALOG_PATH, *([extra] if extra else []))
        self.git("switch", "-q", "integration")

    def wave(self, command, *args, status=0):
        """Use the isolated interpreter, with an explicit target and caller-chosen trailer."""
        argv = [sys.executable, "-I", "-B", str(WAVE), command, "--worktree", str(self.repo)]
        if command.startswith("merge-"):
            argv += ["--trailer", TRAILER]
        result = subprocess.run(argv + list(map(str, args)), env=self.env, cwd=self.repo,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        return result.stdout + result.stderr


@unittest.skipUnless(HAS_GIT, "requires git")
class BranchTests(WaveCase):
    """Partition ownership, completeness and merge safety."""

    def test_merge_checked_tip_with_caller_trailer(self):
        """A branch may start before the integration branch advances."""
        self.translator("first", {"book.open": {"de": plain("Aufmachen", "machine_translated")}})
        self.put("later", "after the fork")
        self.save("Advance", "later")
        spec = ["--branch", "first", "de", self.keys]
        self.assertIn("1 checked", self.wave("check-branch", *spec))
        self.wave("merge-wave", *spec)
        self.assertEqual(self.git("rev-parse", "HEAD^2").stdout, self.git("rev-parse", "first").stdout)
        self.assertTrue(self.git("log", "-1", "--format=%B").stdout.strip().endswith(TRAILER))
        self.assertEqual(catalog.Catalog.load(self.path).units("book.open", "de")[0].value, "Aufmachen")

    def test_later_refusal_prevents_every_merge(self):
        """An unrelated file or overlapping assignment fails before the valid branch moves HEAD."""
        for name, extra in (("good", None), ("wrong", "extra"), ("again", None)):
            self.translator(name, {"book.open": {"de": plain("Aufmachen")}}, extra)
        for name, reason in (("wrong", "extra"), ("again", "overlapping")):
            error = self.wave("merge-wave", "--branch", "good", "de", self.keys,
                              "--branch", name, "de", self.keys, status=1)
            self.assertIn(reason, error)
            self.assertEqual(self.git("rev-parse", "HEAD").stdout, self.git("rev-parse", "main").stdout)

    def test_scope_and_completeness(self):
        """A hand edit must obey the same state and plural checks as a normal batch."""
        incomplete = translate.plural_localization({"one": "%lld Buch"}, "translated")
        for name, key, values, reason in (
            ("foreign", "book.open", {"fr": plain("Ouvrir")}, "more than de"),
            ("outside", "book.close", {"de": plain("Schließen")}, "unassigned"),
            ("blank", "book.open", {"de": plain(" ")}, "empty value"),
            ("pending", "book.open", {"de": plain("Auf", "needs_review")}, "not translated"),
            ("forms", "book.count", {"de": incomplete}, "missing: other"),
        ):
            with self.subTest(name=name):
                self.translator(name, {key: values})
                keys = self.write("count.json", [key]) if name == "forms" else self.keys
                self.assertIn(reason, self.wave("check-branch", "--branch", name, "de", keys, status=1))
        both = self.write("both.json", ["book.open", "book.close"])
        self.assertIn("missing translation", self.wave("check-branch", "--branch", "pending", "de", both, status=1))
