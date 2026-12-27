"""Tests of needed_files.py and of `run-area.py --needed-files`: a run of a few test classes compiles only the test files they need."""
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import testkit_path  # noqa: F401  (puts Scripts/test on the path)
import needed_files
import testkit

# The repository's root: Scripts/agents/tests is three folders below it.
ROOT = Path(__file__).resolve().parents[3]


class DeclaredNamesTests(unittest.TestCase):
    """What a file declares for the other files of its bundle."""

    def test_types_functions_and_values_at_the_top_level_count(self):
        source = ("@MainActor\nfinal class FooTests: XCTestCase {\n    func testIt() {}\n}\n"
                  "@MainActor func settle() {\n    let inner = 1\n}\nlet sample = 3\nenum Kind { case one }\ntypealias Maker = () -> Void\n")
        self.assertEqual(needed_files.declared_names(source), {"FooTests", "settle", "sample", "Kind", "Maker"})

    def test_what_is_private_does_not_count(self):
        source = "private func helper() {}\nfileprivate struct Box {}\nprivate extension String {\n    func shout() {}\n}\n"
        self.assertEqual(needed_files.declared_names(source), set())

    def test_the_members_that_an_extension_adds_count_and_not_what_is_inside_them(self):
        source = ("extension XCTestCase {\n    static func wave(_ x: Int) -> Int {\n        let deep = 1\n        return deep\n    }\n"
                  "    var calm: Bool { true }\n    private func hidden() {}\n}\nfunc after() {}\n")
        self.assertEqual(needed_files.declared_names(source), {"wave", "calm", "after"})

    def test_an_extension_with_a_protocol_or_an_initializer_counts_as_its_type(self):
        self.assertEqual(needed_files.declared_names("extension Book: Sample {\n    var one: Int { 1 }\n}\n"), {"Book", "one"})
        self.assertEqual(needed_files.declared_names("extension TextMouth.Book {\n    init(sample: Int) {}\n}\n"), {"Book"})


class NeededFilesTests(unittest.TestCase):
    """The files that a class needs in a small tree of its own."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.write("TextMouthProductionTests/Start.swift", "final class TextMouthTestBundle: NSObject {}\n")
        self.write("TextMouthModuleTests/ModuleStart.swift", "final class ModuleTestBundle: NSObject {}\n")

    def write(self, path, text):
        """Writes one Swift file of the tree."""
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def needed(self, *classes):
        """The names of the files that `classes` need, without those that each bundle starts with."""
        found = {Path(path).name for path in needed_files.needed_files(self.root, classes).needed}
        self.assertLessEqual({"Start.swift", "ModuleStart.swift"}, found, "a bundle lost the class it starts with")
        return found - {"Start.swift", "ModuleStart.swift"}

    def test_it_follows_the_names_from_file_to_file_and_leaves_the_others_out(self):
        self.write("TextMouthProductionTests/FooTests.swift", "final class FooTests: BaseCase {\n    func testIt() { }\n}\n")
        self.write("TextMouthProductionTests/BaseCase.swift", "class BaseCase: XCTestCase {\n    let box = makeBox()\n}\n")
        self.write("TextMouthProductionTests/Boxes.swift", "func makeBox() -> Int { 1 }\n")
        self.write("TextMouthProductionTests/BarTests.swift", "final class BarTests: XCTestCase {\n    let foo = FooTests()\n}\n")
        self.assertEqual(self.needed("FooTests"), {"FooTests.swift", "BaseCase.swift", "Boxes.swift"})
        self.assertEqual(self.needed("FooTests/testIt"), self.needed("FooTests"))
        self.assertEqual(needed_files.needed_files(self.root, ["FooTests"]).left_out, ["BarTests.swift"])

    def test_a_comment_needs_nothing(self):
        self.write("TextMouthProductionTests/FooTests.swift", "/// Beside BarTests.\nfinal class FooTests: XCTestCase {\n    // BarTests\n}\n")
        self.write("TextMouthProductionTests/BarTests.swift", "final class BarTests: XCTestCase {}\n")
        self.assertEqual(self.needed("FooTests"), {"FooTests.swift"})

    def test_what_swift_calls_without_its_name_belongs_to_every_run(self):
        self.write("TextMouthProductionTests/FooTests.swift", "final class FooTests: XCTestCase {}\n")
        self.write("TextMouthProductionTests/Printing.swift",
                   "extension DefaultStringInterpolation {\n    mutating func appendInterpolation<T>(_ value: T) {}\n}\n")
        self.assertEqual(self.needed("FooTests"), {"FooTests.swift", "Printing.swift"})

    def test_a_file_with_the_name_of_one_of_the_apps_is_never_left_out(self):
        # The build's setting goes by the name alone, so it would take the app's file away as well.
        self.write("TextMouthProductionTests/FooTests.swift", "final class FooTests: XCTestCase {}\n")
        self.write("TextMouthProductionTests/Twin.swift", "struct TestTwin {}\n")
        self.write("TextMouthProductionTests/Two Words.swift", "struct TwoWords {}\n")
        self.write("TextMouthProductionTests/Other+More.swift", "struct Other {}\n")
        self.write("TextMouth/Models/Twin.swift", "struct Twin {}\n")
        need = needed_files.needed_files(self.root, ["FooTests"])
        self.assertEqual(need.left_out, ["Other+More.swift"])
        self.assertEqual(needed_files.build_setting(need), ["EXCLUDED_SOURCE_FILE_NAMES=Other+More.swift"])

    def test_a_file_that_cannot_be_left_out_brings_what_it_needs(self):
        """Such a file was compiled without the files that it mentions, so the build failed (TL93)."""
        self.write("TextMouthProductionTests/FooTests.swift", "final class FooTests: XCTestCase {}\n")
        self.write("TextMouthProductionTests/FeedSupport.swift", "func press(in world: World) {}\n")
        self.write("TextMouthProductionTests/World.swift", "final class World {}\n")
        self.write("TextMouthiOSUITests/FeedSupport.swift", "func tap() {}\n")
        self.assertEqual(self.needed("FooTests"), {"FooTests.swift", "FeedSupport.swift", "World.swift"})

    def test_a_file_of_the_other_bundle_with_a_needed_ones_name_brings_what_it_needs(self):
        self.write("TextMouthProductionTests/FooTests.swift", "final class FooTests: XCTestCase {\n    let ink = Ink()\n}\n")
        self.write("TextMouthProductionTests/Shared.swift", "struct Ink {}\n")
        self.write("TextMouthModuleTests/Shared.swift", "struct Paper { let maker = Mill() }\n")
        self.write("TextMouthModuleTests/Mill.swift", "struct Mill {}\n")
        self.assertEqual(self.needed("FooTests"), {"FooTests.swift", "Shared.swift", "Mill.swift"})

    def test_nothing_to_leave_out_makes_no_setting(self):
        self.assertEqual(needed_files.build_setting(needed_files.needed_files(self.root, [])), [])


class RepositoryTests(unittest.TestCase):
    """What the tool assumes of this repository."""

    def test_the_principal_classes_are_the_bundles_own(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        plist = (ROOT / testkit.TESTS_FOLDER / "Info.plist").read_text(encoding="utf-8")
        named = re.findall(r"NSPrincipalClass</key>\s*<string>\$\(PRODUCT_MODULE_NAME\)\.(\w+)", plist)
        named += re.findall(r"INFOPLIST_KEY_NSPrincipalClass: \$\(PRODUCT_MODULE_NAME\)\.(\w+)", project)
        self.assertEqual(set(needed_files.PRINCIPAL_CLASSES), set(named))

    def test_the_folders_are_those_of_the_mac_test_bundles(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        folders = set()
        for target in testkit.MAC_TEST_FOLDERS:
            section = re.search(rf"^  {target}:\n(.*?)(?=^ {{0,2}}\w)", project, re.M | re.S).group(1)
            for source in re.findall(r"^      - (?:path: )?(TextMouth\S+)", section, re.M):
                folders.add(str(Path(source).parent) if source.endswith(".swift") else source)
        self.assertEqual(folders, set(needed_files.TEST_FOLDERS))

    def test_one_class_needs_a_small_part_of_the_files(self):
        """A helper that names half of the bundle would make the tool useless without a word; this says so."""
        for name in ("HostedTestIsolationTests", "GoToPageTests"):
            need = needed_files.needed_files(ROOT, [name])
            self.assertLess(len(need.needed), len(need.left_out) / 4, name)


class RunAreaTests(unittest.TestCase):
    """run-area.py with a stand-in for xcodebuild, which writes its arguments down and fails as it is told."""

    # Prints a compile error in the file `broken` while files are left out (or always), else the log of a run that passed.
    XCODEBUILD = """#!{python} -I
import sys
with open({calls!r}, "a") as calls:
    calls.write(" ".join(sys.argv[1:]) + "\\n")
if {always} or any(word.startswith("EXCLUDED_SOURCE_FILE_NAMES=") for word in sys.argv):
    print("/x/{broken}:5:9: error: cannot find 'makeBox' in scope")
    sys.exit(65)
print("\\t Executed 3 tests, with 0 failures (0 unexpected) in 1.0 (1.1) seconds\\n** TEST SUCCEEDED **")
"""

    def run_area(self, broken, always=False, *more):
        """Runs one class with a build that fails in `broken`; returns (exit status, what was printed, each call's arguments)."""
        with tempfile.TemporaryDirectory() as folder:
            tool, calls = Path(folder) / "xcodebuild", Path(folder) / "calls"
            tool.write_text(self.XCODEBUILD.format(python=sys.executable, calls=str(calls), broken=broken, always=always))
            tool.chmod(0o755)
            calls.touch()  # a dry run makes no call
            done = subprocess.run(
                [sys.executable, "-I", "-B", str(ROOT / "Scripts/test/run-area.py"), "--no-slot", "--needed-files",
                 "--derived-data", f"{folder}/derived", "--log", f"{folder}/log", "HostedTestIsolationTests", *more],
                capture_output=True, text=True, env={**os.environ, "PATH": f"{folder}{os.pathsep}{os.environ['PATH']}"})
            return done.returncode, done.stdout + done.stderr, calls.read_text().splitlines()

    def test_a_test_file_that_misses_another_starts_the_run_again_with_all_files(self):
        status, printed, calls = self.run_area("HostedTestIsolationTests.swift")
        self.assertEqual((status, len(calls)), (0, 2), printed)
        self.assertIn("EXCLUDED_SOURCE_FILE_NAMES=", calls[0])
        self.assertNotIn("EXCLUDED_SOURCE_FILE_NAMES=", calls[1])
        self.assertIn("HostedTestIsolationTests.swift:5: cannot find 'makeBox' in scope", printed)
        self.assertIn("starts again with all of them", printed)

    def test_a_file_that_compiles_in_neither_run_fails_after_the_second(self):
        status, printed, calls = self.run_area("HostedTestIsolationTests.swift", True)
        self.assertEqual((status, len(calls)), (1, 2), printed)
        self.assertIn("ERROR HostedTestIsolationTests.swift:5", printed)

    def test_an_error_in_the_app_fails_at_once(self):
        status, printed, calls = self.run_area("BookInfoBar.swift")
        self.assertEqual((status, len(calls)), (1, 1), printed)

    def test_a_repeated_run_leaves_the_files_out_of_its_one_build(self):
        status, printed, calls = self.run_area("BookInfoBar.swift", False, "--repeat", "2", "--dry-run")
        self.assertEqual(status, 0, printed)
        self.assertEqual([line.count("EXCLUDED_SOURCE_FILE_NAMES=") for line in printed.splitlines()], [1, 0, 0])


if __name__ == "__main__":
    unittest.main()
