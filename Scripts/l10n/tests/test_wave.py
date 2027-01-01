"""Exercise wave.py through its command line in disposable repositories only."""
import contextlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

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
        # A machine-chosen word (check), which a consistency pass may change.
        self.glossary = self.write(GLOSSARY, {"terms": [
            {"term": "Book", "translations": {"de": {"text": "Buch", "check": True}}}]})
        # Merges go through the catalog's own driver, as in a clone where `make l10n-merge-driver` ran.
        self.define_catalog_driver()
        self.save("Base", ids.CATALOG_PATH, GLOSSARY, ".gitattributes")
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
        if command.startswith("merge-") or command == "fit-glossary":
            argv += ["--into", "integration", "--trailer", TRAILER]
        result = subprocess.run(argv + list(map(str, args)), env=self.env, cwd=self.repo,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        # A failed child unittest may include its own traceback in wave's diagnostic.
        self.assertFalse(result.stderr.startswith("Traceback"), result.stderr)
        return result.stdout + result.stderr


@unittest.skipUnless(HAS_GIT, "requires git")
class BranchTests(WaveCase):
    """Partition ownership, completeness and merge safety."""

    def test_merge_never_touches_main_or_a_dirty_integration_checkout(self):
        """The worktree option alone does not authorize merging into the wrong branch."""
        self.translator("ready", {"book.open": {"de": plain("Aufmachen")}})
        spec = ["--branch", "ready", "de", self.keys]
        self.git("switch", "-q", "main")
        self.assertIn("integration branch", self.wave("merge-wave", *spec, status=1))
        # A clean checkout of another branch, such as another agent's worktree named by mistake.
        self.git("switch", "-q", "-c", "feature")
        self.assertIn("has feature checked out, not integration", self.wave("merge-wave", *spec, status=1))
        self.git("switch", "-q", "integration")
        self.put(GLOSSARY, "uncommitted work")
        self.assertIn("tracked edits", self.wave("merge-wave", *spec, status=1))
        self.assertEqual(self.glossary.read_text(encoding="utf-8"), "uncommitted work")
        self.assertEqual(self.git("rev-parse", "HEAD").stdout, self.git("rev-parse", "main").stdout)
        self.assertEqual(self.git("rev-parse", "feature").stdout, self.git("rev-parse", "main").stdout)

    def test_git_leaves_no_process_at_work_in_the_scratch_repository(self):
        """A process that goes on in .git after its command could write there while the test's folder is cleared (Q83)."""
        self.env["GIT_TRACE"] = "1"
        self.put("one", "text")
        self.git("add", "one")
        said = self.git("commit", "-m", "One").stderr
        self.assertIn("git commit", said)
        self.assertNotIn("maintenance", said)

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

    def test_a_wave_merges_every_translator(self):
        """Two translators of one language, holding neighbouring IDs, each land in a merge of their own."""
        self.translator("de-1", {"book.close": {"de": plain("Schließen")}})
        forms = {"one": "%lld Buch", "other": "%lld Bücher"}
        self.translator("de-2", {"book.count": {"de": translate.plural_localization(forms, "translated")}})
        close, count = self.write("close.json", ["book.close"]), self.write("count.json", ["book.count"])
        self.wave("merge-wave", "--branch", "de-1", "de", close, "--branch", "de-2", "de", count)
        merged = catalog.Catalog.load(self.path)
        self.assertEqual(translate.translation_of(merged, "book.close", "de"), "Schließen")
        self.assertEqual(translate.translation_of(merged, "book.count", "de"), forms)
        self.assertEqual([self.git("rev-parse", "HEAD^2", "HEAD^1^2").stdout],
                         [self.git("rev-parse", "de-2", "de-1").stdout])

    def test_a_merge_git_cannot_finish_is_undone(self):
        """A later branch that changed a merged ID differently stops, leaving nothing half merged to commit."""
        self.translator("first", {"book.open": {"de": plain("Aufmachen")}})
        self.translator("second", {"book.open": {"de": plain("Öffne")}})
        self.wave("merge-wave", "--branch", "first", "de", self.keys)
        head = self.git("rev-parse", "HEAD").stdout
        self.assertIn("second is not merged", self.wave("merge-wave", "--branch", "second", "de", self.keys, status=1))
        self.assertEqual(self.git("rev-parse", "HEAD").stdout, head)
        self.assertEqual(self.git("status", "--porcelain", "--untracked-files=no").stdout, "")
        self.assertEqual(translate.translation_of(catalog.Catalog.load(self.path), "book.open", "de"), "Aufmachen")

    def test_later_refusal_prevents_every_merge(self):
        """An unrelated file or overlapping assignment fails before the valid branch moves HEAD."""
        for name, extra in (("good", None), ("wrong", "extra"), ("again", None)):
            self.translator(name, {"book.open": {"de": plain("Aufmachen")}}, extra)
        for name, reason in (("wrong", "extra"), ("again", "overlapping")):
            error = self.wave("merge-wave", "--branch", "good", "de", self.keys,
                              "--branch", name, "de", self.keys, status=1)
            self.assertIn(reason, error)
            self.assertEqual(self.git("rev-parse", "HEAD").stdout, self.git("rev-parse", "main").stdout)

    def test_check_branch_reports_every_refusal(self):
        """As check_lang_branch.py did, one run names each refused branch, not only the first."""
        self.translator("outside", {"book.close": {"de": plain("Schließen")}})
        self.translator("foreign", {"book.open": {"fr": plain("Ouvrir")}})
        self.translator("good", {"book.open": {"de": plain("Aufmachen")}})
        message = self.wave("check-branch", *[arg for name in ("outside", "foreign", "good")
                                              for arg in ("--branch", name, "de", self.keys)], status=1)
        for line in ("outside changed unassigned IDs", "foreign changed more than de", "good: 1 changed",
                     "2 of 3 branches refused\n"):
            self.assertIn(line, message)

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

    def test_empty_and_unknown_id_files_give_distinct_refusals(self):
        """An empty ID file says so instead of printing a blank unknown-ID list."""
        self.translator("good", {"book.open": {"de": plain("Aufmachen")}})
        empty = self.write("empty.json", [])
        unknown = self.write("unknown.json", ["no.such.id"])
        empty_message = self.wave("check-branch", "--branch", "good", "de", empty, status=1)
        self.assertIn("at least one active ID", empty_message)
        self.assertNotIn("unknown or inactive", empty_message)
        unknown_message = self.wave("check-branch", "--branch", "good", "de", unknown, status=1)
        self.assertIn('unknown or inactive IDs: "no.such.id"', unknown_message)

    def test_check_branch_on_main_requires_explicit_base(self):
        """Running check-branch on main without --base refuses instead of diffing an integration branch against main."""
        self.put("integration-only.txt", "on integration")
        self.save("Integration work", "integration-only.txt")
        self.git("switch", "-q", "-c", "from-integration")
        cat = catalog.Catalog.load(self.path)
        cat.strings["book.open"]["localizations"]["de"] = plain("Aufmachen")
        cat.save()
        self.save("Translate", ids.CATALOG_PATH)
        self.git("switch", "-q", "main")
        spec = ["--branch", "from-integration", "de", self.keys]
        self.assertIn("pass --base REF", self.wave("check-branch", *spec, status=1))
        self.assertIn("1 checked", self.wave("check-branch", "--base", "integration", *spec))

    def test_merge_wave_merges_the_checked_tip_even_if_the_branch_moves(self):
        """Advancing a branch between check_branch and merge_tip never pulls the unchecked commit into the merge."""
        self.translator("moving", {"book.open": {"de": plain("Aufmachen")}})
        checked_sha = self.git("rev-parse", "moving").stdout.strip()
        spec = importlib.util.spec_from_file_location("l10n_wave", WAVE)
        wave_mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(wave_mod)
        real_merge_tip = wave_mod.merge_tip

        def move_then_merge(args, tip, branch, code):
            """Point the branch at an unchecked commit with an extra file right before merging."""
            blob = subprocess.run(["git", "hash-object", "-w", "--stdin"], cwd=self.repo, env=self.env,
                                  input="unchecked\n", capture_output=True, text=True, check=True).stdout.strip()
            tree = self.git("rev-parse", f"{tip}^{{tree}}").stdout.strip()
            entries = self.git("ls-tree", tree).stdout + f"100644 blob {blob}\tsneaky\n"
            new_tree = subprocess.run(["git", "mktree"], cwd=self.repo, env=self.env,
                                      input=entries, capture_output=True, text=True, check=True).stdout.strip()
            moved = self.git("commit-tree", new_tree, "-p", tip, "-m", "Unchecked move").stdout.strip()
            self.git("update-ref", f"refs/heads/{branch}", moved)
            return real_merge_tip(args, tip, branch, code)

        argv = ["merge-wave", "--worktree", str(self.repo), "--into", "integration", "--trailer", TRAILER,
                "--branch", "moving", "de", str(self.keys)]
        with mock.patch.dict(os.environ, self.env), \
                mock.patch.object(wave_mod, "merge_tip", side_effect=move_then_merge), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(wave_mod.main(argv), 0)
        self.assertEqual(self.git("rev-parse", "HEAD^2").stdout.strip(), checked_sha)
        self.assertNotEqual(self.git("rev-parse", "moving").stdout.strip(), checked_sha)
        self.assertFalse((self.repo / "sneaky").exists())


@unittest.skipUnless(HAS_GIT, "requires git")
class ReviewTests(WaveCase):
    """The reviewer's scratch files and what a native speaker will read afterwards."""

    def test_untracked_review_is_not_folded_into_a_commit(self):
        """An existing draft in the output location belongs to its author."""
        self.translator("review", {"book.open": {"de": plain("Aufmachen")}})
        path = self.put("Scripts/l10n/reviews/de.json", "unfinished")
        record = self.write("record.json", [])
        message = self.wave("merge-review", "--branch", "review", "de", self.keys, "--part", "1",
                            "--reviewer", "Team", "--record", record, status=1)
        self.assertIn("untracked", message)
        self.assertEqual(path.read_text(encoding="utf-8"), "unfinished")
        self.assertEqual(self.git("rev-parse", "HEAD").stdout, self.git("rev-parse", "main").stdout)

    def test_dump_and_batch_apply_by_id_with_plural_english(self):
        """Use real apply on a temporary catalog to check the batch contract end to end."""
        forms = {"one": "%lld Buch", "other": "%lld Bücher"}
        self.cat.strings["book.count"]["localizations"]["de"] = translate.plural_localization(forms, "machine_translated")
        self.cat.save(self.path)
        keys = self.write("more.json", ["book.open", "book.close", "book.count"])
        out = self.repo / "dump"
        opts = ["--lang", "de", "--out", out]
        self.wave("review-dump", *opts, self.keys, keys)
        chunk = (out / "chunk-01.txt").read_text(encoding="utf-8")
        self.assertIn("[1] en: Open\n     de: Öffnen\n     note: Button", chunk)
        self.assertIn("one: %lld Buch | other: %lld Bücher", chunk)
        self.assertEqual(read(out / "index.json")["ids"], {"1": "book.open", "2": "book.count"})
        revised = {"one": "%lld Band", "other": "%lld Bände"}
        changes = self.write("changes.json", [{"n": 2, "translation": revised, "why": "term: volume"}])
        self.wave("review-batch", *opts, changes)
        batch = read(out / "batch-changes.json")
        self.assertEqual(batch["items"][0]["english"], {"one": "%lld book", "other": "%lld books"})
        self.assertEqual(read(out / "record.json")["attempts"][0]["before"], forms)
        done = subprocess.run([sys.executable, "-I", "-B", str(HERE.parent / "l10n.py"), "apply",
                               str(out / "batch-changes.json"), "--catalog", str(self.path), "--glossary", str(self.glossary)],
                              cwd=self.repo, env=self.env, capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(translate.translation_of(catalog.Catalog.load(self.path), "book.count", "de"), revised)
        # A file with a good fix and a bad one is refused whole: no batch, and the record as it was.
        mixed = self.write("mixed.json", [{"n": 1, "translation": "Aufmachen", "why": "natural: shorter"},
                                          {"n": 3, "translation": "?", "why": "wrong number"}])
        self.assertIn("no entry", self.wave("review-batch", *opts, mixed, status=1))
        self.assertEqual(len(read(out / "record.json")["attempts"]), 1)
        self.assertFalse((out / "batch-mixed.json").exists())

    def test_review_history_is_filtered_and_committed_by_part(self):
        """Record only fixes still present, keeping earlier parts and the original before text."""
        path = "Scripts/l10n/reviews/de.json"
        self.write(path, {"language": "de", "reviews": [{"part": 1}, {"part": 2, "fixes": []}]})
        self.save("Earlier parts", path)
        opts = ["--lang", "de", "--out", "dump"]
        self.wave("review-dump", *opts, self.keys)
        for after in ("Auf", "Aufmachen"):
            fixes = self.write("fix.json", [{"n": 1, "translation": after, "why": "term: " + after}])
            self.wave("review-batch", *opts, fixes)
        records = read(self.repo / "dump/record.json")["attempts"]
        self.assertEqual(len(records), 2)
        records[1]["before"] = "Auf"
        records.append(dict(records[0], id="book.close", after="Zu"))
        record = self.write("dump/record.json", {"language": "de", "attempts": records})
        second = self.write("second.json", ["book.close"])
        self.translator("review", {"book.open": {"de": plain("Aufmachen")}, "book.close": {"de": plain("Schließen")}})
        self.wave("merge-review", "--branch", "review", "de", self.keys, second, "--part", "2",
                  "--reviewer", "Team", "--record", record)
        reviews = json.loads(self.git("show", "HEAD:" + path).stdout)["reviews"]
        self.assertEqual([review["part"] for review in reviews], [1, 2])
        self.assertEqual(reviews[1]["reviewer"], "Team")
        self.assertEqual(reviews[1]["fixes"], [dict(records[1], before="Öffnen")])
        self.assertEqual(reviews[1]["fixes"][0]["key"], "Open")
        self.assertEqual(self.git("log", "-2", "--format=%B").stdout.count(TRAILER), 2)

    def test_a_whole_language_review_needs_no_id_file(self):
        """Part 4, the words carried across the parts, is checked against every ID, as the source's all.keys.json was."""
        forms = translate.plural_localization({"one": "%lld Buch", "other": "%lld Bücher"}, "translated")
        self.translator("words", {"book.open": {"de": plain("Aufmachen")}, "book.close": {"de": plain("Schließen")},
                                  "book.count": {"de": forms}})
        record = self.write("record.json", {"language": "de", "attempts": [
            {"id": "book.close", "english": "Close", "before": "Zu", "after": "Schließen", "why": "term: a test"}]})
        self.wave("merge-review", "--branch", "words", "de", "--part", "4", "--reviewer", "Team", "--record", record)
        review = json.loads(self.git("show", "HEAD:Scripts/l10n/reviews/de.json").stdout)["reviews"][0]
        self.assertEqual((review["part"], review["areas"], [fix["id"] for fix in review["fixes"]]),
                         (4, ["the whole language"], ["book.close"]))

    def test_a_record_that_is_not_the_branchs_is_refused_before_the_merge(self):
        """Another language's record, or one with an ID outside the assignment, leaves the recorded part and HEAD alone."""
        path = "Scripts/l10n/reviews/de.json"
        self.cat.strings["book.open"]["localizations"]["fr"] = plain("Ouvrir")
        self.cat.save(self.path)
        self.write(path, {"language": "de", "reviews": [{"part": 1, "fixes": [{"id": "book.open"}]}]})
        self.save("French, and a recorded German part", ids.CATALOG_PATH, path)
        # A French review's record, made by the real commands, given by mistake for German.
        self.wave("review-dump", "--lang", "fr", "--out", "fr", self.keys)
        self.wave("review-batch", "--lang", "fr", "--out", "fr",
                  self.write("fix.json", [{"n": 1, "translation": "Ouvrir le livre", "why": "natural: a test"}]))
        outside = self.write("outside.json", {"language": "de", "attempts": [
            {"id": "book.close", "english": "Close", "before": "Zu", "after": "Schließen", "why": "term: a test"}]})
        self.translator("review", {"book.open": {"de": plain("Aufmachen")}})
        head = self.git("rev-parse", "HEAD").stdout
        for record, reason in ((self.repo / "fr/record.json", "not a review record for de"), (outside, "unassigned")):
            with self.subTest(reason=reason):
                message = self.wave("merge-review", "--branch", "review", "de", self.keys, "--part", "1",
                                    "--reviewer", "Team", "--record", record, status=1)
                self.assertIn(reason, message)
                self.assertEqual(self.git("rev-parse", "HEAD").stdout, head)
                self.assertEqual(read(self.repo / path)["reviews"][0]["fixes"], [{"id": "book.open"}])

    def test_merge_review_can_be_rerun_once_its_merge_stands(self):
        """Re-running merge-review after the branch merged skips re-merging and refreshes the part record."""
        self.translator("review", {"book.open": {"de": plain("Aufmachen")}})
        record = self.write("record.json", {"language": "de", "attempts": [
            {"id": "book.open", "english": "Open", "before": "Öffnen", "after": "Aufmachen", "why": "natural: clearer"}]})
        args = ["--branch", "review", "de", self.keys, "--part", "1", "--reviewer", "Team", "--record", record]
        self.wave("merge-review", *args)
        head = self.git("rev-parse", "HEAD").stdout
        # Identical rerun leaves HEAD unchanged.
        self.wave("merge-review", *args)
        self.assertEqual(self.git("rev-parse", "HEAD").stdout, head)
        # Rerun with updated metadata updates the record without a second merge commit.
        self.wave("merge-review", *args, "--area", "library")
        self.assertEqual(self.git("rev-parse", "HEAD^").stdout, head)
        review = json.loads(self.git("show", "HEAD:Scripts/l10n/reviews/de.json").stdout)["reviews"][0]
        self.assertEqual((review["areas"], [fix["id"] for fix in review["fixes"]]), (["library"], ["book.open"]))


@unittest.skipUnless(HAS_GIT, "requires git")
class ConsistencyTests(WaveCase):
    """Fit changes in memory, then require the target repository's tests to agree."""

    def setUp(self):
        """A tiny independent glossary test rejects one spelling and checks the file it actually reads."""
        super().setUp()
        test = "Scripts/l10n/tests/test_glossary_file.py"
        self.put(test, '''import unittest
from pathlib import Path

class Terms(unittest.TestCase):
    def test_no_rejected_spelling(self):
        """A repository rule unknown to the fitter."""
        self.assertNotIn("Rejected", Path("Scripts/l10n/glossary.json").read_text(encoding="utf-8"))
''')
        self.save("Glossary rules", test)

    def test_collisions_and_subterms(self):
        """Keep an alternate match, reject a misleading compound and accept a new word."""
        changes = self.write("changes.json", [
            {"term": "Volume", "text": "BÚCH", "match": ["Band"]},
            {"term": "Book List", "text": "Liste"},
            {"term": "Chapter", "text": "Kapitel"},
            {"term": "Part", "text": "Kapitel"},
        ])
        result = self.wave("fit-glossary", "--lang", "de", changes, "--out", "accepted.json")
        for term in ("Book List", "Volume", "Part"):
            self.assertIn(term, result)
        self.assertEqual({item["term"] for item in read(self.repo / "accepted.json")}, {"Book", "Chapter"})
        terms = read(self.glossary)["terms"]
        self.assertEqual(terms[0]["translations"]["de"]["match"], ["Buch", "Band"])
        self.assertEqual(terms[1]["translations"]["de"], {"text": "Kapitel", "check": True})
        self.assertEqual(self.git("diff", "--name-only", "HEAD^", "HEAD").stdout.strip(), GLOSSARY)

    def test_a_settled_word_and_an_entrys_own_fields_are_kept(self):
        """A word with no check flag keeps its text; restating a word keeps its stems, note and flag."""
        settled = {"text": "Buch", "match": ["buch", "büch"], "note": "Apple's word"}
        self.write(GLOSSARY, {"terms": [
            {"term": "Book", "translations": {"de": settled}},
            {"term": "Library", "translations": {"de": {"text": "Bibliothek"}}},
            {"term": "Chapter", "translations": {"de": {"text": "Kapitel", "check": True}}}]})
        self.save("Settled words", GLOSSARY)
        # A change with no text is malformed, settled word or not.
        textless = self.write("textless.json", [{"term": "Book", "match": ["buch"]}])
        self.assertIn("needs a `text`", self.wave("fit-glossary", "--lang", "de", textless, status=1))
        changes = self.write("changes.json", [{"term": "Book", "text": "Buch"}, {"term": "Library", "text": "Mediathek"},
                                              {"term": "Chapter", "text": "Abschnitt"}])
        self.assertIn("dropped: Library", self.wave("fit-glossary", "--lang", "de", changes))
        terms = {term["term"]: term["translations"]["de"] for term in read(self.glossary)["terms"]}
        self.assertEqual(terms, {"Book": settled, "Library": {"text": "Bibliothek"},
                                 "Chapter": {"text": "Abschnitt", "check": True}})

    def test_failing_glossary_tests_preserve_original_and_head(self):
        """An unexplained failure cannot leave a bad glossary in the integration tree."""
        original, head = self.glossary.read_bytes(), self.git("rev-parse", "HEAD").stdout
        changes = self.write("changes.json", [{"term": "Book", "text": "Rejected"}])
        self.assertIn("choose a new file", self.wave("fit-glossary", "--lang", "de", changes,
                                                    "--out", changes, status=1))
        self.assertIn("glossary tests failed", self.wave("fit-glossary", "--lang", "de", changes, status=1))
        self.assertEqual(self.glossary.read_bytes(), original)
        self.assertEqual(self.git("rev-parse", "HEAD").stdout, head)

    def test_consistency_requires_whole_language_then_commits_glossary(self):
        """An incomplete pass cannot merge even when the edited ID is complete."""
        changes = self.write("terms.json", [{"term": "Book", "text": "Band"}])
        self.translator("partial", {"book.close": {"de": plain("Schließen")}})
        self.assertIn("book.count", self.wave("merge-consistency", "--branch", "partial", "de", changes, status=1))
        self.translator("complete", {"book.close": {"de": plain("Schließen")},
                                     "book.count": {"de": translate.plural_localization(
                                         {"one": "%lld Band", "other": "%lld Bände"}, "translated")}})
        self.wave("merge-consistency", "--branch", "complete", "de", changes)
        self.assertEqual(read(self.glossary)["terms"][0]["translations"]["de"]["text"], "Band")
        self.assertEqual(self.git("rev-parse", "HEAD^^2").stdout, self.git("rev-parse", "complete").stdout)
        self.assertEqual(self.git("log", "-2", "--format=%B").stdout.count(TRAILER), 2)

    def test_failed_later_consistency_merge_keeps_earlier_glossary_commit(self):
        """Each pass commits its glossary right after its merge, so a later conflict leaves earlier passes whole."""
        de_forms = translate.plural_localization({"one": "%lld Band", "other": "%lld Bände"}, "translated")
        fr_forms = translate.plural_localization({"one": "%lld livre", "many": "%lld de livres", "other": "%lld livres"}, "translated")
        self.translator("de-pass", {"book.close": {"de": plain("Schließen")}, "book.count": {"de": de_forms}})
        self.translator("fr-pass", {"book.open": {"fr": plain("Ouvrir")}, "book.close": {"fr": plain("Fermer")},
                                    "book.count": {"fr": fr_forms}})
        # Advance integration with a conflicting French translation on book.open.
        cat = catalog.Catalog.load(self.path)
        cat.strings["book.open"]["localizations"]["fr"] = plain("Lancer")
        cat.save()
        self.save("Conflicting French", ids.CATALOG_PATH)
        de_changes = self.write("de.json", [{"term": "Book", "text": "Band"}])
        fr_changes = self.write("fr.json", [{"term": "Book", "text": "Livre"}])
        message = self.wave("merge-consistency", "--branch", "de-pass", "de", de_changes,
                            "--branch", "fr-pass", "fr", fr_changes, status=1)
        self.assertIn("fr-pass is not merged", message)
        self.assertEqual(self.git("status", "--porcelain", "--untracked-files=no").stdout, "")
        terms = read(self.glossary)["terms"][0]["translations"]
        self.assertEqual(terms["de"]["text"], "Band")
        self.assertNotIn("fr", terms)


@unittest.skipUnless(HAS_GIT, "requires git")
class PartitionTests(WaveCase):
    """Check exact ownership, ordering and size against the same IDs as todo."""

    def test_shared_ids_pending_states_and_unknown_locations(self):
        """A shared key belongs to one feature even if the locations list reverses their order."""
        self.cat.strings.update({
            "old.item": {"extractionState": "stale"},
            "private.item": {"shouldTranslate": False},
            "done.item": {"localizations": {"de": plain("Lesen", "machine_translated")}},
            "common.item": {"localizations": {"de": plain("Lesen", "needs_review")}},
            "lost.place": {"localizations": {"de": plain("")}},
        })
        self.cat.save(self.path)
        library = {"file": "TextMouth/Views/Library/List.swift"}
        feeds = {"file": "TextMouth/Views/Feeds/Feeds.swift"}
        locations = self.write("places.json", {"Localizable": {
            "common.item": [feeds, library], "book.count": [library], "book.close": [feeds]}})
        opts = ["--lang", "de", "--out", "tasks", "--locations", locations, "--size", "2"]
        self.wave("partition", *opts)
        files = sorted((self.repo / "tasks").glob("*.json"))
        groups = [read(path) for path in files]
        self.assertEqual(groups, [["book.count", "common.item"], ["book.close", "lost.place"]])
        self.assertCountEqual(sum(groups, []), translate.pending_keys(self.cat, "de"))
        self.assertIn("empty directory", self.wave("partition", *opts, status=1))

    def test_default_splits_at_a_feature_boundary_without_a_short_tail(self):
        """A size in range that keeps a feature whole wins over an even split."""
        self.cat.strings.clear()
        places = {}
        for n in range(1400):
            key = f"item.id{n}"
            feature = "Library" if n < 660 else "Reader"
            places[key] = [{"file": f"Views/{feature}/Screen.swift"}]
            self.cat.strings[key] = {"localizations": {"en": plain("Item")}}
        self.cat.save(self.path)
        locations = self.write("locations.json", {"Localizable": places})
        self.wave("partition", "--lang", "de", "--out", "parts", "--locations", locations)
        groups = [read(path) for path in sorted((self.repo / "parts").glob("*.json"))]
        self.assertEqual(list(map(len, groups)), [660, 740])
        self.assertCountEqual(sum(groups, []), self.cat.strings.keys())

    def test_scan_and_small_remainder(self):
        """Use the checkout's Swift calls directly when no saved locations were given."""
        self.put("TextMouth/Views/Library/List.swift",
                 '// Translators: A count.\nlet value = InterfaceText.line("book.count", "%lld books")\n')
        original = self.path.read_bytes()
        self.wave("partition", "--lang", "de", "--out", "small")
        self.assertEqual(read(self.repo / "small/area01-library.keys.json"), ["book.count", "book.close"])
        self.assertEqual(self.path.read_bytes(), original)
        self.assertIn("positive", self.wave("partition", "--lang", "de", "--out", "bad", "--size", "0", status=2))

    def test_malformed_location_is_refused_without_traceback(self):
        """A location entry missing its file path names the bad key instead of raising KeyError."""
        for bad in ([{"line": 1}], "not-a-list", [{"file": 42}]):
            with self.subTest(bad=bad):
                locations = self.write("bad-places.json", {"Localizable": {"book.close": bad}})
                message = self.wave("partition", "--lang", "de", "--out", "out", "--locations", locations, status=2)
                self.assertIn("malformed location for book.close", message)
