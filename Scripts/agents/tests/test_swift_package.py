"""Tests of Scripts/swift_package.py, and of the test scripts that compile the project's own files with swiftc
through it: Scripts/test/markup-stack-proof.py and Scripts/test/kf8-fuzz/build-reader.py. Scripts/l10n/verify_packs.py
is tested beside it (test_verify_packs.ProbeCommandTests).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Since R108's M3 the modules declare `package` types and members, which a compile of their files sees only with
-package-name: `make l10n-check` stopped there (modfeeds' finding of December 5, 2026), and the test scripts had the
same gap. A file that imports one of the modules also links its library. Nothing here compiles: the tests read the
commands the scripts would run.
"""
import importlib.util
import re
import tempfile
import unittest
from pathlib import Path

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)

# swift_package.py is in Scripts, beside Scripts/agents; the test scripts are in Scripts/test.
SCRIPTS = AGENTS.parent
PROJECT = SCRIPTS.parent / "project.yml"


def load(name, path):
    """The module at `path`, loaded under `name` (the test scripts have hyphens in their names)."""
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


swift_package = load("swift_package", SCRIPTS / "swift_package.py")
markup_stack_proof = load("markup_stack_proof", SCRIPTS / "test" / "markup-stack-proof.py")
build_reader = load("build_reader", SCRIPTS / "test" / "kf8-fuzz" / "build-reader.py")

# An import of one of the project's modules, read apart from swift_package's own pattern.
MODULE_IMPORT = re.compile(r"^(?:@testable )?import (TextMouth\w+)$", re.MULTILINE)


def imported(paths):
    """The project's modules that the Swift files `paths` import, by this test's own reading."""
    return {name for path in paths for name in MODULE_IMPORT.findall(Path(path).read_text(encoding="utf-8"))}


class SwiftPackageTests(unittest.TestCase):
    """What the helper reads from project.yml, and what it makes of a compile's sources."""

    def write(self, folder, name, text):
        """Writes `text` to `folder`/`name` and returns its path."""
        path = Path(folder) / name
        path.write_text(text, encoding="utf-8")
        return path

    def test_the_package_name_is_the_projects_setting(self):
        settings = [line.split(":", 1)[1].strip() for line in PROJECT.read_text(encoding="utf-8").splitlines()
                    if line.strip().startswith("SWIFT_PACKAGE_NAME:")]
        self.assertEqual(len(settings), 1)
        self.assertEqual(swift_package.package_name(), settings[0])
        self.assertEqual(swift_package.package_flags(), ["-package-name", settings[0]])

    def test_the_modules_are_the_load_lists_with_base_lowest_and_each_a_target(self):
        modules = swift_package.modules()
        self.assertEqual(modules[0], "TextMouthBase")
        self.assertLess(modules.index("TextMouthArchives"), modules.index("TextMouthParsers"))
        self.assertEqual(len(modules), len(set(modules)))
        text = PROJECT.read_text(encoding="utf-8")
        for module in modules:
            self.assertRegex(text, rf"(?m)^  {module}:$")

    def test_a_file_links_the_highest_module_it_imports_and_those_below(self):
        with tempfile.TemporaryDirectory() as folder:
            project = self.write(folder, "project.yml", "settings:\n  base:\n"
                                 "    SWIFT_PACKAGE_NAME: Probe\n"
                                 "    TEXTMOUTH_MODULES_LOAD: -force_load $(DIR)/libLow.a -force_load $(DIR)/libMid.a"
                                 " -force_load $(DIR)/libHigh.a\n")
            mid = self.write(folder, "Mid.swift", "import Foundation\nimport Mid\n")
            high = self.write(folder, "High.swift", "@testable import High\n")
            none = self.write(folder, "None.swift", "import Foundation\n// import High\nlet text = \"import High\"\n")
            products = Path(folder) / "products"
            self.assertEqual(swift_package.package_flags(project), ["-package-name", "Probe"])
            self.assertEqual(swift_package.modules(project), ["Low", "Mid", "High"])
            self.assertEqual(swift_package.libraries([mid], products, project), [products / "libLow.a", products / "libMid.a"])
            self.assertEqual(swift_package.libraries([none, high], products, project),
                             [products / "libLow.a", products / "libMid.a", products / "libHigh.a"])
            self.assertEqual(swift_package.libraries([none], products, project), [])

    def test_a_project_without_the_setting_stops_with_its_name(self):
        with tempfile.TemporaryDirectory() as folder:
            project = self.write(folder, "project.yml", "settings:\n  base:\n    # SWIFT_PACKAGE_NAME: Probe\n")
            with self.assertRaises(SystemExit) as stop:
                swift_package.package_name(project)
            self.assertIn("SWIFT_PACKAGE_NAME", str(stop.exception))


class SwiftcScriptTests(unittest.TestCase):
    """The test scripts' compiles: in the project's package, linking each module their files import, from files that
    are there."""

    def assert_in_the_package(self, command):
        """`command` puts its compile in the project's package."""
        at = command.index("-package-name")
        self.assertEqual(command[at + 1], swift_package.package_name())

    def test_the_markup_proof_compiles_in_the_package_and_links_what_the_guard_imports(self):
        self.assertEqual([str(path) for path in markup_stack_proof.GUARD_SOURCES if not path.exists()], [])
        modules = imported(markup_stack_proof.GUARD_SOURCES)
        # MarkupGuard words its refusal with TextMouthBase's InterfaceText.
        self.assertIn("TextMouthBase", modules)
        for release in (False, True):
            command = markup_stack_proof.compile_command("proof", release)
            self.assert_in_the_package(command)
            products = markup_stack_proof.PRODUCTS / ("Release" if release else "Debug")
            for module in modules:
                self.assertIn(str(products / f"lib{module}.a"), command)

    def test_the_kf8_reader_compiles_in_the_package_and_links_what_its_files_import(self):
        sources = build_reader.sources()
        self.assertEqual([path for path in sources if not Path(path).exists()], [])
        modules = imported(sources)
        # The entry reader reads its limits from TextMouthArchives (M5).
        self.assertIn("TextMouthArchives", modules)
        command = build_reader.compile_command("/nowhere/reader", "/nowhere")
        self.assert_in_the_package(command)
        for module in modules:
            self.assertIn(f"{build_reader.PRODUCTS}/lib{module}.a", command)
        self.assertIn(build_reader.ROOT + "/TextMouth/Parsers/ArchiveEntryReader.swift", command)


if __name__ == "__main__":
    unittest.main()
