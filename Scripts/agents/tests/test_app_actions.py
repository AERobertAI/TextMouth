"""Tests of Scripts/app_actions.py: whether the system can find and run the actions of a built app (FR128).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Each test makes a small app of its own: an Info.plist, the metadata of one action, tables in two languages, and a program that
holds nothing but the types it lists for the Swift runtime.
"""
import contextlib
import importlib.util
import io
import json
import plistlib
import struct
import tempfile
import unittest
from pathlib import Path

from heavy_lock_case import AGENTS

SPEC = importlib.util.spec_from_file_location("app_actions", AGENTS.parent / "app_actions.py")
app_actions = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(app_actions)

# Where the made program's one segment begins when it runs. The file's header and commands take the first bytes of it.
BASE, CONTENT = 0x100000000, 0x400
# The kinds a type's descriptor may have, as the tests name them.
MODULE, STRUCTURE = 0, 17


def program(types, module="TextMouth"):
    """A program whose runtime list holds the structures `types` of `module`: names first, then descriptors, then the list."""
    content, places = bytearray(), {}
    for name in (module, *types):
        places[name] = len(content)
        content += name.encode() + b"\0"
    content += bytes(-len(content) % 4)

    def descriptor(kind, name, parent):
        """Adds a descriptor and returns its place. Its two pointers count from where they are themselves."""
        place = len(content)
        up = parent - (place + 4) if parent is not None else 0
        content.extend(struct.pack("<Iii", kind, up, places[name] - (place + 8)))
        return place

    owner = descriptor(MODULE, module, None)
    described = [descriptor(STRUCTURE, name, owner) for name in types]
    listed = len(content)
    for place in described:
        content += struct.pack("<i", place - len(content))
    section = app_actions.SECTION.pack(b"__swift5_types", b"__TEXT", BASE + CONTENT + listed, 4 * len(described), *[0] * 8)
    size = CONTENT + len(content)
    segment = app_actions.SEGMENT.pack(app_actions.SEGMENT_COMMAND, app_actions.SEGMENT.size + len(section), b"__TEXT",
                                       BASE, size, 0, size, 5, 5, 1, 0)
    header = struct.pack("<8I", app_actions.MAGIC, 0, 0, 2, 1, len(segment + section), 0, 0)
    return (header + segment + section).ljust(CONTENT, b"\0") + bytes(content)


def metadata(table="Intents"):
    """What Xcode writes for one action with one phrase, as far as the script reads it. The title is looked up in `table`."""
    title = {"key": "common.whereAmI", "defaultValue": "Where Am I?", "table": table}
    return {
        "actions": {"WhereAmIIntent": {"mangledTypeName": "9TextMouth14WhereAmIIntentV", "title": title}},
        "entities": {},
        "autoShortcutProviderMangledName": "9TextMouth0aB9ShortcutsV",
        "autoShortcuts": [{"shortTitle": title, "phraseTemplates": [{"key": "Where am I in ${applicationName}"}]}],
    }


class AppActionsTests(unittest.TestCase):
    """The report on an app, and each thing that can be wrong with it."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = Path(folder.name) / "TextMouth.app"

    def make(self, types=("WhereAmIIntent", "TextMouthShortcuts"), phone=True, trained=("en", "es"), held=None):
        """Makes the app: with `types` in its program, Siri trained in the languages `trained`, and the metadata `held`."""
        contents = self.app if phone else self.app / "Contents"
        resources, programs = (contents, contents) if phone else (contents / "Resources", contents / "MacOS")
        for folder in (resources / "Metadata.appintents", programs):
            folder.mkdir(parents=True, exist_ok=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "TextMouth"}))
        (programs / "TextMouth").write_bytes(program(types))
        (resources / "Metadata.appintents" / "extract.actionsdata").write_text(json.dumps(held or metadata()))
        for language, title, phrase in (("en", "Where Am I?", "Where am I in ${applicationName}"),
                                        ("es", "¿Dónde estoy?", "Dónde estoy en ${applicationName}")):
            folder = resources / f"{language}.lproj"
            folder.mkdir()
            (folder / "Intents.strings").write_text(f'"common.whereAmI" = "{title}";\n', encoding="utf-8")
            (folder / "AppShortcuts.strings").write_text(f'"Where am I in ${{applicationName}}" = "{phrase}";\n', encoding="utf-8")
            if language in trained:
                (folder / "nlu.appintents").mkdir()
                (folder / "nlu.appintents" / "nlu.lzfse").write_bytes(b"12345")
        return resources

    def run_on_app(self):
        """(exit status, what it printed, what it printed to standard error) for the app."""
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            status = app_actions.main([str(self.app)])
        return status, out.getvalue(), err.getvalue()

    def problems(self):
        """The problems it names."""
        return [line[len("PROBLEM: "):] for line in self.run_on_app()[1].splitlines() if line.startswith("PROBLEM: ")]

    def test_a_whole_app_is_reported_without_a_problem(self):
        self.make()
        status, said, _ = self.run_on_app()
        self.assertEqual(status, 0, said)
        self.assertIn("actions: WhereAmIIntent\n", said)
        self.assertIn("phrases for Siri: Where am I in ${applicationName}\n", said)
        self.assertIn("types the metadata names: TextMouth.TextMouthShortcuts, TextMouth.WhereAmIIntent\n", said)
        self.assertIn("languages: 2, with 1 lines and 1 phrases each; Siri trained in 2\n", said)
        self.assertIn(" 10 of trained phrases", said)

    def test_a_type_the_linker_dropped_is_named(self):
        self.make(types=["WhereAmIIntent"])
        self.assertEqual(self.run_on_app()[0], 1)
        self.assertEqual([problem.split(" in the program")[0] for problem in self.problems()], ["no type TextMouth.TextMouthShortcuts"])

    def test_a_line_that_languages_lack_is_named_once(self):
        resources = self.make()
        (resources / "es.lproj" / "Intents.strings").write_text('"common.pause" = "Pausa";')
        (resources / "es.lproj" / "AppShortcuts.strings").unlink()
        self.assertEqual(self.problems(), ["Intents.strings has no line common.whereAmI in es",
                                           "AppShortcuts.strings has no line Where am I in ${applicationName} in es"])

    def test_a_line_in_a_table_the_app_has_not_is_named(self):
        self.make(held=metadata(table="Localizable"))
        self.assertEqual(self.problems(), ["common.whereAmI is looked up in the table Localizable, which the app doesn't have"])

    def test_an_iphone_app_needs_siri_trained_in_every_language(self):
        self.make(trained=["en"])
        self.assertEqual(self.problems(), ["Siri is trained for the phrases of 1 languages of 2"])

    def test_a_mac_app_has_no_trained_phrases(self):
        self.make(phone=False, trained=[])
        self.assertEqual(self.problems(), [])

    def test_an_app_without_metadata_has_no_actions_for_the_system(self):
        resources = self.make()
        (resources / "Metadata.appintents" / "extract.actionsdata").unlink()
        self.assertEqual(self.problems(), ["the app has no Metadata.appintents, so the system knows none of its actions"])

    def test_what_cannot_be_read_is_refused(self):
        status, _, said = self.run_on_app()
        self.assertEqual(status, 2)
        self.assertIn("it has no Info.plist", said)
        resources = self.make()
        (resources / "TextMouth").write_bytes(struct.pack(">2I", 0xCAFEBABE, 2).ljust(64, b"\0"))
        status, _, said = self.run_on_app()
        self.assertEqual(status, 2)
        self.assertIn("no 64-bit Mach-O file for one processor", said)
        (resources / "en.lproj" / "Intents.strings").write_text("")
        (resources / "TextMouth").write_bytes(program(["WhereAmIIntent", "TextMouthShortcuts"]))
        status, _, said = self.run_on_app()
        self.assertEqual(status, 2)
        self.assertIn("en.lproj/Intents.strings as a table of lines", said)


if __name__ == "__main__":
    unittest.main()
