"""Tests of github_only.py and of what run-area.py makes of it (TL120): which test classes run on GitHub's Mac only."""
import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import testkit_path  # noqa: F401  (puts Scripts/test on the path)
import github_only
import difflint
import testkit

# The repository's root: Scripts/agents/tests is three folders below it.
ROOT = Path(__file__).resolve().parents[3]


def load_run_area():
    """run-area.py as a module (its name has a hyphen, so it cannot be imported by name)."""
    spec = importlib.util.spec_from_file_location("run_area", ROOT / "Scripts/test/run-area.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# One class of each kind: a direct call, a shared helper, a helper reached through another, an extension in another
# file, a subclass of a class that skips, a class of its own that only has a private helper with a shared helper's
# name elsewhere, and names that only comments and strings mention.
HELPERS = """extension XCTestCase {
    func askAndAnswer() throws {
        try assertOnlyTheAnswerActs("Delete")
    }
    func askTwice() throws {
        try askAndAnswer()
    }
}
"""
CASES = """final class DirectTests: XCTestCase {
    func testIt() throws {
        try skipUnlessMenusMayOpen()
    }
}
final class HelperTests: XCTestCase {
    func testIt() throws {
        try askAndAnswer()
    }
}
final class ChainTests: XCTestCase {
    func testIt() throws {
        try askTwice()
    }
}
final class ExtendedTests: XCTestCase {
    func testQuiet() {}
}
class BaseTests: XCTestCase {
    func testBase() throws {
        try TestMachine.skipUnlessGitHubRunner("why")
    }
}
final class ChildTests: BaseTests {
    func testChild() {}
}
final class QuietTests: XCTestCase {
    // skipUnlessMenusMayOpen() is only mentioned here
    func testIt() {
        XCTAssertEqual("askTwice()", "askTwice()")
        panel.askTwice()
    }
}
"""
EXTENSION = """extension ExtendedTests {
    func testMenu() throws {
        try skipUnlessMenusMayOpen()
    }
}
"""


class ClassesTests(unittest.TestCase):
    """The classes a small tree of test files says hold such tests."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name, text in (("Helpers", HELPERS), ("Cases", CASES), ("ExtendedTests+Menus", EXTENSION)):
            file = self.root / "TextMouthProductionTests" / f"{name}.swift"
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text, encoding="utf-8")

    def test_direct_calls_helpers_extensions_and_base_classes_count(self):
        self.assertEqual(github_only.classes_with_github_only(self.root),
                         {"DirectTests", "HelperTests", "ChainTests", "ExtendedTests", "BaseTests", "ChildTests"})

    def test_the_classes_of_changed_files_are_the_ones_those_files_declare_or_extend(self):
        files = ["TextMouthProductionTests/ExtendedTests+Menus.swift", "TextMouthProductionTests/Gone.swift"]
        self.assertEqual(github_only.classes_declared_in(self.root, files), {"ExtendedTests"})


class RealTreeTests(unittest.TestCase):
    """This repository's own tests: the skips are still found, so a renamed helper is noticed."""

    def test_deep_markup_walks_skip_before_building_the_fixture(self):
        """Check the guards without executing a walk that could overflow the worker stack (Q90, Q99)."""
        folder = ROOT / "TextMouthProductionTests"
        # Pin the original cases so a moved or renamed test cannot quietly leave the check empty.
        required = {
            "DAISYMalformedXMLTests.swift": {
                "testNCCNestedThousandsDeepIsReadOnAWorkerStack",
                "testAHeadingsLinkNestedThousandsDeepIsFoundOnAWorkerStack",
            },
            "EPUBPageListTests.swift": {"testAPageListBesideMarkupNestedThousandsDeepIsReadOnAWorkerStack"},
            "EPUBHeadingRecoveryTests.swift": {"testNavigationDocumentNestedThousandsDeepIsReadOnAWorkerStack"},
        }
        for filename, names in required.items():
            code = difflint.mask_swift((folder / filename).read_text(encoding="utf-8")).code
            walks = {name: body for name, _, body in github_only._functions(code, github_only._scopes(code))
                     if ".withoutDepthLimit" in body}
            self.assertFalse(names - walks.keys(), f"Missing depth tests in {filename}: {names - walks.keys()}")
            for name, body in walks.items():
                with self.subTest(method=name):
                    self.assertTrue(body.lstrip().startswith("try TestMachine.skipUnlessGitHubRunner("), name)

    def test_the_skip_message_and_the_three_calls_are_in_the_sources(self):
        support = (ROOT / "TextMouthProductionTests/HostedTestIsolationSupport.swift").read_text(encoding="utf-8")
        self.assertIn(github_only.SKIP_REASON, support)
        menus = (ROOT / "TextMouthProductionTests/AccessibilityTestSupport.swift").read_text(encoding="utf-8")
        for name in ("func skipUnlessMenusMayOpen", "func assertOnlyTheAnswerActs"):
            self.assertIn(name, menus)

    def test_a_class_with_a_menu_is_found_and_the_support_types_are_not_classes(self):
        found = github_only.classes_with_github_only(ROOT)
        self.assertIn("BrailleSettingsViewTests", found)
        self.assertNotIn("XCTestCase", found)
        self.assertLess(len(found), len(testkit.mac_test_classes(ROOT)) // 4)


class SkippedInALogTests(unittest.TestCase):
    """What a run's log says it left to GitHub."""

    LOG = ("/r/A.swift:3: -[TextMouthProductionTests.MenuTests testOne] : Test skipped - It opens a menu, "
           "so it runs on GitHub's runner only\n"
           "/r/A.swift:9: -[TextMouthProductionTests.MenuTests testTwo] : Test skipped - It opens a menu, "
           "so it runs on GitHub's runner only\n"
           "/r/B.swift:4: -[TextMouthModuleTests.FileTests testOne] : Test skipped - no sample here\n")

    def test_only_the_skips_of_this_reason_count_once_each(self):
        self.assertEqual(github_only.skipped_classes(self.LOG), ["MenuTests"])

    def test_the_run_writes_the_list_that_sends_them(self):
        run_area = load_run_area()
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            subprocess.run(["git", "init", "-q", folder], check=True)
            subprocess.run(["git", "-C", folder, "-c", "user.name=T", "-c", "user.email=t@example.invalid",
                            "commit", "-q", "--allow-empty", "-m", "one"], check=True)
            log = root / "run.log"
            log.write_text(self.LOG, encoding="utf-8")
            self.assertEqual(run_area.left_to_github(root, str(log), ["FileTests"], "me"), [])
            lines = run_area.left_to_github(root, str(log), ["MenuTests/testOne", "FileTests"], "me")
            self.assertIn("MenuTests", lines[0])
            self.assertIn("mac-list.py send build/lists/github-only-me.json", lines[-1])
            listed = json.loads((root / "build/lists/github-only-me.json").read_text(encoding="utf-8"))
            part = listed["list"][0]
            self.assertEqual((part["kind"], part["request"]), ("mac-tests", {"classes": ["MenuTests"]}))
            self.assertEqual(len(part["version"]), 40)


class CommandLineTests(unittest.TestCase):
    """run-area.py --github-only, run as it is typed."""

    def test_it_prints_the_classes_and_a_count_without_a_build(self):
        run = subprocess.run([sys.executable, "-I", "-B", str(ROOT / "Scripts/test/run-area.py"), "--github-only"],
                             capture_output=True, text=True, check=True, cwd=ROOT)
        lines = run.stdout.splitlines()
        self.assertIn("BrailleSettingsViewTests", lines)
        self.assertRegex(lines[-1], r"^\d+ classes, with \d+ tests, hold tests that run on GitHub's Mac only$")


if __name__ == "__main__":
    unittest.main()
