"""Tests of the --tests option of Scripts/ios/typecheck.py: the Mac's hosted tests, type-checked.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Every test works in a throwaway repository inside a temporary folder, points the
script's work folder, results, and heavy-work lock there, and stands in for the
`swift build` command, so no test builds anything, reads the real repository's
work folders, or touches the Mac's real lock.
"""
import contextlib
import importlib.util
import io
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from heavy_lock_case import AGENTS
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set by heavy_lock_case)

# typecheck.py is in Scripts/ios, beside Scripts/agents.
_spec = importlib.util.spec_from_file_location("typecheck", AGENTS.parent / "ios" / "typecheck.py")
typecheck = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(typecheck)

# A project.yml with the hosted test target among other targets, as the real one lists its sources.
PROJECT_YML = """\
targets:
  TextMouth:
    sources:
      - TextMouth
      - TextMouthTests/Sources/Tests/NotMine.swift
  TextMouthProductionTests:
    type: bundle.unit-test
    sources:
      - TextMouthProductionTests
      # A comment between the entries.
      - TextMouthTests/Sources/Tests/ListedA.swift
      - TextMouthTests/Sources/Tests/ListedB.swift
    settings:
      base:
        PRODUCT_NAME: x
  TextMouthiOSTests:
    sources:
      - TextMouthiOSTests
      # A Mac test file the iPhone's unit tests share, listed by path.
      - TextMouthProductionTests/FirstTests.swift
    settings:
      base:
        PRODUCT_NAME: y
"""

# The files of the throwaway repository: path to text.
FILES = {
    "project.yml": PROJECT_YML,
    "TextMouth/App.swift": "// app\n",
    "TextMouth/Resources/R.txt": "resource\n",
    "TextMouth/Localization/Localizable.xcstrings": "{}",
    "Vendor/lame/include/lame.h": "// h\n",
    "TextMouthBraille/include/b.h": "// h\n",
    "TextMouthFFmpeg/include/f.h": "// h\n",
    "TextMouthProductionTests/FirstTests.swift": "// first\n",
    "TextMouthProductionTests/Info.plist": "<plist/>\n",
    "TextMouthProductionTests/performance-baselines.json": "{}\n",
    "TextMouthTests/Sources/Tests/ListedA.swift": "// a\n",
    "TextMouthTests/Sources/Tests/ListedB.swift": "// b\n",
    "TextMouthTests/Sources/Tests/NotMine.swift": "// not listed for the tests\n",
    "TextMouthiOSTests/PhoneTests.swift": "// the iPhone's own\n",
    "TextMouthiOSUITests/LibraryUITests.swift": "import XCTest\n",
    "TextMouthiOSUITests/Notes.txt": "not Swift\n",
    "Scripts/test/areas.conf": "[demo] a demo area\nFirstTests\n",
    str(typecheck.RESOLVED): json.dumps({"pins": [
        {"identity": identity, "location": f"https://example.invalid/{identity}", "state": {"revision": "0" * 40}}
        for identity, _, _ in typecheck.PACKAGES]}),
}


class TypecheckTestsCase(unittest.TestCase):
    """A throwaway repository holding FILES, committed, and a temporary work area."""

    def git(self, *args):
        """Runs git in the throwaway repository; returns its output."""
        return subprocess.run(["git", "-C", str(self.repo), *args], capture_output=True, text=True,
                              check=True).stdout.strip()

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.repo = self.folder / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "t@example.invalid")
        self.git("config", "user.name", "T")
        self.git("config", "commit.gpgsign", "false")
        for name, text in FILES.items():
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "files")
        self.commit = self.git("rev-parse", "HEAD")
        self.src = self.folder / "work" / "src"
        self.assertTrue(str(self.src).startswith(str(self.folder)))


class SourceTests(TypecheckTestsCase):
    """Which files the tests' copy holds."""

    def test_the_listed_files_are_those_of_the_hosted_test_target_only(self):
        self.assertEqual(typecheck.listed_test_files(self.repo, self.commit),
                         ["TextMouthTests/Sources/Tests/ListedA.swift", "TextMouthTests/Sources/Tests/ListedB.swift"])

    def test_a_project_without_the_target_is_refused(self):
        (self.repo / "project.yml").write_text("targets:\n  TextMouth:\n    settings:\n")
        self.git("commit", "-q", "-am", "no tests")
        with self.assertRaises(RuntimeError):
            typecheck.listed_test_files(self.repo, self.git("rev-parse", "HEAD"))

    def test_the_tests_copy_holds_the_swift_files_of_the_folder_and_the_listed_ones_only(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=True)
        found = sorted(str(p.relative_to(self.src / typecheck.TEST_TARGET)) for p in
                       (self.src / typecheck.TEST_TARGET).rglob("*") if p.is_file())
        self.assertEqual(found, ["FirstTests.swift", "_ListedInProjectYml/ListedA.swift",
                                 "_ListedInProjectYml/ListedB.swift"],
                         "the target's folder should hold only Swift files, and the listed ones in their own folder")
        self.assertTrue((self.src / "TextMouth" / "App.swift").exists())

    def test_the_listed_files_of_the_iphone_target_are_the_mac_files_it_shares(self):
        self.assertEqual(typecheck.listed_test_files(self.repo, self.commit, typecheck.IOS_TEST_TARGET),
                         ["TextMouthProductionTests/FirstTests.swift"])

    def test_the_iphone_tests_copy_holds_its_own_files_and_the_shared_ones_beside_them(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="ios")
        found = sorted(str(p.relative_to(self.src / typecheck.IOS_TEST_TARGET)) for p in
                       (self.src / typecheck.IOS_TEST_TARGET).rglob("*") if p.is_file())
        self.assertEqual(found, ["PhoneTests.swift", "_SharedWithTheMac/FirstTests.swift"])

    def list_more_for_the_iphone(self, extra):
        """Commits a project.yml whose iPhone unit target lists `extra` (lines under its sources) after its own entries,
        with the files those lines name; returns the new commit."""
        for name in ("Extra/ByPath.swift", "MoreTests/InFolder.swift", "MoreTests/Deeper/Nested.swift",
                     "MoreTests/Notes.txt", "Fixtures/Pack/Ignored.swift"):
            (self.repo / name).parent.mkdir(parents=True, exist_ok=True)
            (self.repo / name).write_text(f"// {name}\n")
        project = PROJECT_YML.replace("      - TextMouthProductionTests/FirstTests.swift\n",
                                      "      - TextMouthProductionTests/FirstTests.swift\n" + extra)
        (self.repo / "project.yml").write_text(project)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "more for the iPhone")
        return self.git("rev-parse", "HEAD")

    # A file by `path:`, a listed folder, and a folder reference, as XcodeGen reads them (TL61).
    MORE = ("      - path: Extra/ByPath.swift\n      - MoreTests\n"
            "      - path: Fixtures/Pack\n        type: folder\n        buildPhase: resources\n")

    def test_a_path_entry_and_a_listed_folders_swift_files_are_listed_and_copied_for_the_iphone(self):
        """TL61: the type-check read only `- X.swift` lines, so a `path:` entry or a listed folder escaped it; the one
        reader of the list lists their Swift files, at a commit and in the working tree, and the copy holds them."""
        commit = self.list_more_for_the_iphone(self.MORE)
        expected = ["TextMouthProductionTests/FirstTests.swift", "Extra/ByPath.swift", "MoreTests/Deeper/Nested.swift",
                    "MoreTests/InFolder.swift"]
        self.assertEqual(typecheck.listed_test_files(self.repo, commit, typecheck.IOS_TEST_TARGET), expected)
        self.assertEqual(typecheck.listed_test_files(self.repo, typecheck.WORKTREE, typecheck.IOS_TEST_TARGET), expected)
        typecheck.prepare_sources(self.repo, commit, self.src, census=False, tests="ios")
        found = sorted(str(p.relative_to(self.src / typecheck.IOS_TEST_TARGET)) for p in
                       (self.src / typecheck.IOS_TEST_TARGET).rglob("*") if p.is_file())
        self.assertEqual(found, ["PhoneTests.swift", "_SharedWithTheMac/ByPath.swift", "_SharedWithTheMac/FirstTests.swift",
                                 "_SharedWithTheMac/InFolder.swift", "_SharedWithTheMac/Nested.swift"])

    def test_an_entry_the_reader_cannot_read_is_refused_not_passed_over(self):
        commit = self.list_more_for_the_iphone("      - path: MoreTests\n        excludes: [\"Deeper/*\"]\n")
        with self.assertRaisesRegex(RuntimeError, r"project\.yml at \w+: line \d+: `excludes`"):
            typecheck.listed_test_files(self.repo, commit, typecheck.IOS_TEST_TARGET)

    def test_the_iphone_tests_copy_holds_the_interface_tests_swift_files_only(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="ios")
        found = sorted(p.name for p in (self.src / typecheck.IOS_UI_TEST_TARGET).rglob("*") if p.is_file())
        self.assertEqual(found, ["LibraryUITests.swift"])

    def test_the_mac_tests_copy_holds_no_interface_tests(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=True)
        self.assertFalse((self.src / typecheck.IOS_UI_TEST_TARGET).exists())

    def test_the_census_copy_holds_all_of_the_mac_tests_and_the_area_list(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="census")
        self.assertTrue((self.src / typecheck.TEST_TARGET / "FirstTests.swift").exists())
        self.assertFalse((self.src / typecheck.IOS_TEST_TARGET).exists())

    def test_without_tests_the_copy_holds_no_test_files(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False)
        self.assertFalse((self.src / typecheck.TEST_TARGET).exists())
        self.assertFalse((self.src / "project.yml").exists())


class CensusTests(TypecheckTestsCase):
    """What the tests census finds before and after its builds."""

    def test_a_file_that_imports_a_module_the_iphone_lacks_is_found_without_a_build(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="census")
        (self.src / typecheck.TEST_TARGET / "Power.swift").write_text("import XCTest\n@testable import TextMouth\nimport IOKit.pwr_mgt\n")
        (self.src / typecheck.TEST_TARGET / "Plain.swift").write_text("import Foundation\nimport XCTest\n")
        asked = []

        def fake_swiftc(command, **options):
            """The compiler: it lacks IOKit and has everything else."""
            asked.append(Path(command[-1]).read_text().strip())
            return SimpleNamespace(returncode=1 if "IOKit" in asked[-1] else 0)

        with mock.patch.object(typecheck.subprocess, "run", fake_swiftc):
            found = typecheck.unavailable_imports(self.src, "/sdk", "26.0", lambda text: None)
        self.assertEqual(found, {"Power.swift": ["IOKit.pwr_mgt"]})
        self.assertNotIn("import XCTest", asked, "the test framework is not asked about")

    def test_those_files_are_left_out_of_the_first_build_and_the_closure_ends_when_a_build_is_clean(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="census")
        skipped_seen = []

        def build(skipped):
            """A build that is clean once nothing but the file named is left out."""
            skipped_seen.append(list(skipped))
            return "Build of target: 'TextMouthProductionTests' complete!\n"

        result = typecheck.run_census(build, self.src, lambda text: None, None, {"FirstTests.swift": ["IOKit"]})
        self.assertEqual(skipped_seen, [["FirstTests.swift"]])
        self.assertTrue(result["ok"])
        self.assertEqual(result["skipped"]["FirstTests.swift"]["messages"], ["no such module 'IOKit' on iOS"])

    def test_a_build_that_names_a_file_makes_the_next_one_leave_it_out(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="census")
        seen = []

        def build(skipped):
            """The first build fails in FirstTests; the second is clean."""
            seen.append(list(skipped))
            if not skipped:
                return f"{self.src / typecheck.TEST_TARGET / 'FirstTests.swift'}:3:1: error: cannot find 'NSWindow' in scope\n"
            return "Build of target: 'TextMouthProductionTests' complete!\n"

        result = typecheck.run_census(build, self.src, lambda text: None)
        self.assertEqual(seen, [[], ["FirstTests.swift"]])
        self.assertEqual(result["skipped"]["FirstTests.swift"]["round"], 1)


class PackageTests(TypecheckTestsCase):
    """The package written around the copy."""

    def package(self, tests):
        """The text of the Package.swift written for a copy with or without the tests."""
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=tests)
        typecheck.write_package(self.src, self.folder / "pkgs", "macos", "26.0", tests)
        return (self.src / "Package.swift").read_text()

    def test_the_tests_package_has_the_hosted_test_target_on_the_app(self):
        text = self.package(tests=True)
        self.assertIn(f'.testTarget(\n            name: "{typecheck.TEST_TARGET}"', text)
        self.assertIn(f'path: "{typecheck.TEST_TARGET}"', text)
        self.assertIn('"TextMouth",', text.split(".testTarget(")[1], "the test target does not depend on the app")

    def test_swift_cmark_is_built_from_the_vendored_copy_and_is_no_package(self):
        # Since December 6, 2026 the copy in Vendor/swift-cmark is compiled by two targets of the probe's own, as
        # project.yml's CMarkGFM target builds it, and the app and the tests link them by name; the Swift package is gone.
        for tests in (False, True):
            text = self.package(tests=tests)
            self.assertNotIn("'cmark'", text)
            self.assertNotIn("package: \"cmark\"", text)
            self.assertIn('name: "cmark-gfm",\n            path: "Vendor/swift-cmark/src"', text)
            self.assertIn('dependencies: ["cmark-gfm"],\n            path: "Vendor/swift-cmark/extensions"', text)
            # Every target that links the vendored code (the app, and with tests, the test target) names both.
            self.assertGreaterEqual(text.count('"cmark-gfm-extensions",'), 2 if tests else 1)
        self.assertEqual([identity for identity, _folder, _name in typecheck.PACKAGES], ["zipfoundation"])

    def test_the_iphone_package_names_its_target_its_folder_and_where_xctest_is(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="ios")
        with mock.patch.object(typecheck, "run", lambda *a, **k: SimpleNamespace(stdout="/platform\n")):
            typecheck.write_package(self.src, self.folder / "pkgs", "ios", "26.0", "ios")
        text = (self.src / "Package.swift").read_text()
        self.assertIn(f'name: "{typecheck.IOS_TEST_TARGET}"', text)
        self.assertIn(f'path: "{typecheck.IOS_TEST_TARGET}"', text)
        self.assertIn('"-F", "/platform/Developer/Library/Frameworks"', text)

    def test_the_iphone_package_has_the_interface_test_target_on_xctest_alone(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="ios")
        with mock.patch.object(typecheck, "run", lambda *a, **k: SimpleNamespace(stdout="/platform\n")):
            typecheck.write_package(self.src, self.folder / "pkgs", "ios", "26.0", "ios")
        text = (self.src / "Package.swift").read_text()
        block = text.split(f'name: "{typecheck.IOS_UI_TEST_TARGET}"')[1].split("),")[0]
        self.assertIn(f'path: "{typecheck.IOS_UI_TEST_TARGET}"', block)
        self.assertNotIn("dependencies", block, "the interface tests drive the app from outside and link none of it")
        self.assertIn('"-F", "/platform/Developer/Library/Frameworks"', block, "XCTest is found as the unit tests find it")
        self.assertEqual(text.count(".testTarget("), 2)

    def test_only_the_iphone_tests_package_has_the_interface_test_target(self):
        for kind, platform in ((True, "macos"), ("census", "ios"), (False, "ios")):
            typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=kind)
            with mock.patch.object(typecheck, "run", lambda *a, **k: SimpleNamespace(stdout="/platform\n")):
                typecheck.write_package(self.src, self.folder / "pkgs", platform, "26.0", kind)
            self.assertNotIn(typecheck.IOS_UI_TEST_TARGET, (self.src / "Package.swift").read_text(), (kind, platform))

    def test_the_string_catalog_is_not_an_unhandled_resource_of_either_platforms_app(self):
        # The catalog is the pack's source, in no app's resources; SwiftPM warns about every file of a target it does not handle, and a
        # warning about it is a failure of the type-check, so both platforms' app targets leave the catalog file out. Only
        # the file, not its folder: TextMouth/Localization/ holds Swift sources too (FR39), which the type-check must
        # compile.
        for platform in ("macos", "ios"):
            typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=False)
            with mock.patch.object(typecheck, "run", lambda *a, **k: SimpleNamespace(stdout="/platform\n")):
                typecheck.write_package(self.src, self.folder / "pkgs", platform, "26.0", False)
            block = (self.src / "Package.swift").read_text().split('path: "TextMouth",')[1].split("swiftSettings")[0]
            self.assertIn('"Localization/Localizable.xcstrings"', block, platform)
            self.assertNotIn('"Localization"', block, f"{platform}: the folder itself is not left out")

    def test_files_to_skip_are_left_out_of_the_target(self):
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests="census")
        typecheck.write_package(self.src, self.folder / "pkgs", "macos", "26.0", "census", ["FirstTests.swift"])
        self.assertRegex((self.src / "Package.swift").read_text(), r'exclude: \[[^\]]*"FirstTests.swift"')

    def test_the_plain_package_has_no_test_target(self):
        self.assertNotIn(".testTarget(", self.package(tests=False))

    def test_only_the_iphone_app_links_the_braille_library_and_liblouis(self):
        # The iPhone app calls the braille translation in its own process (DR34), so its package builds both C targets
        # and its app depends on them; the Mac app's braille helper links them instead, so the Mac's package has
        # neither.
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False)
        typecheck.write_package(self.src, self.folder / "pkgs", "ios", "26.0")
        ios = (self.src / "Package.swift").read_text()
        app = ios.split(".executableTarget(")[1]
        for name in ("liblouis", typecheck.BRAILLE_LIBRARY_TARGET):
            self.assertIn(f'.target(\n            name: "{name}"', ios)
            self.assertIn(f'"{name}",', app, f"the iPhone app does not depend on {name}")
        self.assertIn('exclude: ["main.c", "include"]', ios, "the helper's main is built into the iPhone's library")
        self.assertIn(f'publicHeadersPath: "{typecheck.NO_PUBLIC_HEADERS}"', ios)
        # SwiftPM refuses a public-headers folder that is not there, so the iPhone's package makes each one, empty.
        for folder in ("Vendor/liblouis", "TextMouthBraille"):
            headers = self.src / folder / typecheck.NO_PUBLIC_HEADERS
            self.assertTrue(headers.is_dir(), headers)
            self.assertEqual(list(headers.iterdir()), [], headers)
        mac = self.package(tests=False)
        self.assertNotIn("liblouis", mac)
        self.assertNotIn(typecheck.BRAILLE_LIBRARY_TARGET, mac)
        # SwiftPM makes a module of each C target's name, so the library's target must not be named as its module is.
        self.assertNotEqual(typecheck.BRAILLE_LIBRARY_TARGET, "TextMouthBrailleLibrary")

    def test_only_the_iphone_app_links_the_ffmpeg_sessions_stand_in(self):
        # The iPhone app runs the FFmpeg session in its own process (FMT54), and the session needs FFmpeg's own
        # build, so the iPhone's package builds a stand-in of it and its app depends on that; the Mac app runs the
        # session in its helper, so the Mac's package has neither.
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False)
        typecheck.write_package(self.src, self.folder / "pkgs", "ios", "26.0")
        ios = (self.src / "Package.swift").read_text()
        app = ios.split(".executableTarget(")[1]
        self.assertIn(f'.target(\n            name: "{typecheck.FFMPEG_SESSION_STUB_TARGET}"', ios)
        self.assertIn(f'"{typecheck.FFMPEG_SESSION_STUB_TARGET}",', app, "the iPhone app does not link the stand-in")
        folder = self.src / typecheck.FFMPEG_SESSION_STUB_FOLDER
        self.assertEqual((folder / "session_stub.c").read_text(), typecheck.FFMPEG_SESSION_STUB)
        self.assertEqual(list((folder / typecheck.NO_PUBLIC_HEADERS).iterdir()), [])
        # SwiftPM makes a module of the target's name, which must not be the session's own module.
        self.assertNotEqual(typecheck.FFMPEG_SESSION_STUB_TARGET, "TextMouthFFmpegSession")
        mac = self.package(tests=False)
        self.assertNotIn(typecheck.FFMPEG_SESSION_STUB_TARGET, mac)
        self.assertFalse((self.src / typecheck.FFMPEG_SESSION_STUB_FOLDER / "session_stub.c").exists())

    def test_the_stand_in_defines_every_function_the_sessions_header_declares(self):
        # A function the header gains without its stand-in would fail the iPhone's type-check only at the link; this
        # names it at once. The header is the repository's own; each declaration is a line ending its name with "(",
        # outside comments, and the stand-in must define each name once.
        header = (AGENTS.parent.parent / "TextMouthFFmpeg" / "include" / "TextMouthFFmpegSession.h").read_text()
        code = re.sub(r"/\*.*?\*/", "", header, flags=re.S)
        declared = set(re.findall(r"\b(tmff_\w+)\(", code))
        self.assertIn("tmff_session_next", declared, "no declaration was read from the header")
        defined = re.findall(r"^[\w][\w \*]*\b(tmff_\w+)\([^;]*\{", typecheck.FFMPEG_SESSION_STUB, flags=re.M)
        self.assertEqual(sorted(defined), sorted(declared))


# The layering's conf of a tree with modules (Scripts/layers/layers.conf's form), and the module targets its project.yml
# has: Base on both platforms, Parsers on the Mac alone, Feeds and Search (peers) on the Mac; Archives has no target.
MODULES_CONF = "# the layers\nTextMouth/Base\nTextMouth/Archives\nTextMouth/Parsers\nTextMouth/Feeds TextMouth/Search\n"
MODULE_TARGETS_YML = """\
  TextMouthBase:
    type: library.static
  TextMouthBase_iOS:
    type: library.static
  TextMouthParsers:
    type: library.static
  TextMouthFeeds:
    type: library.static
  TextMouthSearch:
    type: library.static
"""
# A template named like a module, which is no target.
TEMPLATES_YML = "targetTemplates:\n  TextMouthArchives:\n    type: library.static\n"
# The Mac's host-free test bundle, which lists a support file of the hosted bundle's folder by path (TL43).
HOST_FREE_YML = """\
  TextMouthModuleTests:
    type: bundle.unit-test
    sources:
      - TextMouthModuleTests
      - TextMouthProductionTests/FirstTests.swift
    settings:
      base:
        TEST_HOST: ""
"""


class ModuleTests(TypecheckTestsCase):
    """The modules of FR76, each a target of the package once project.yml builds it (TL43)."""

    def add_modules(self, conf=MODULES_CONF, targets=MODULE_TARGETS_YML, host_free=True):
        """Commits the layering's conf, the module targets in project.yml, a file in each module folder (with the
        Parsers module's iPhone folder), and, with `host_free`, the Mac's host-free test bundle and its target."""
        targets += HOST_FREE_YML if host_free else ""
        files = {"Scripts/layers/layers.conf": conf,
                 "project.yml": TEMPLATES_YML + PROJECT_YML.replace("targets:\n", "targets:\n" + targets, 1),
                 "TextMouth/Base/B.swift": "// base\n", "TextMouth/Parsers/P.swift": "// parsers\n",
                 "TextMouth/Parsers/iOS/PI.swift": "// the iPhone's parsers\n", "TextMouth/Feeds/F.swift": "// feeds\n",
                 "TextMouth/Search/S.swift": "// search\n"}
        if host_free:
            files[f"{typecheck.MODULE_TEST_TARGET}/HostFreeTests.swift"] = "import XCTest\n"
        for name, text in files.items():
            (self.repo / name).parent.mkdir(parents=True, exist_ok=True)
            (self.repo / name).write_text(text)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "modules")
        self.commit = self.git("rev-parse", "HEAD")

    def package(self, platform="macos", tests=True):
        """The Package.swift written for the commit's copy, with the modules it builds for `platform`."""
        typecheck.prepare_sources(self.repo, self.commit, self.src, census=False, tests=tests)
        modules = typecheck.module_targets(self.repo, self.commit, platform)
        with mock.patch.object(typecheck, "run", lambda *a, **k: SimpleNamespace(stdout="/platform\n")):
            typecheck.write_package(self.src, self.folder / "pkgs", platform, "26.0", tests, (), modules)
        return (self.src / "Package.swift").read_text()

    @staticmethod
    def block(text, name):
        """The text of the package's target named `name`, from its name to the end of its swiftSettings."""
        return text.split(f'name: "{name}"', 1)[1].split("swiftSettings", 1)[0]

    def test_a_tree_without_the_conf_or_the_module_targets_has_no_modules(self):
        self.assertEqual(typecheck.module_targets(self.repo, self.commit, "macos"), [])
        self.add_modules(targets="")
        self.assertEqual(typecheck.module_targets(self.repo, self.commit, "macos"), [])

    def test_a_module_is_a_folder_of_the_conf_whose_target_the_platform_has(self):
        self.add_modules()
        Module = typecheck.Module
        self.assertEqual(typecheck.module_targets(self.repo, self.commit, "macos"), [
            Module("TextMouthBase", ("TextMouth/Base",), 0), Module("TextMouthParsers", ("TextMouth/Parsers",), 2),
            Module("TextMouthFeeds", ("TextMouth/Feeds",), 3), Module("TextMouthSearch", ("TextMouth/Search",), 3)])
        # The iPhone's twin carries the suffix and the same module name; a template is no target.
        self.assertEqual(typecheck.module_targets(self.repo, self.commit, "ios"), [Module("TextMouthBase", ("TextMouth/Base",), 0)])

    def test_the_working_tree_is_read_as_a_commit_is(self):
        self.add_modules()
        self.assertEqual(typecheck.module_targets(self.repo, typecheck.WORKTREE, "macos"),
                         typecheck.module_targets(self.repo, self.commit, "macos"))

    def test_the_app_and_the_tests_leave_the_modules_folders_out_and_depend_on_them(self):
        self.add_modules()
        text = self.package()
        app = self.block(text, "TextMouth")
        self.assertRegex(app, r'exclude: \[[^\]]*"Base", "Parsers", "Feeds", "Search"\]')
        for name in ("TextMouthBase", "TextMouthParsers", "TextMouthFeeds", "TextMouthSearch"):
            self.assertIn(f'"{name}",', app)
            self.assertIn(f'"{name}",', self.block(text, typecheck.TEST_TARGET))
        self.assertIn('path: "TextMouth/Parsers"', self.block(text, "TextMouthParsers"))

    def test_a_module_depends_on_the_modules_of_lower_lines_and_never_on_a_peer(self):
        self.add_modules()
        text = self.package()
        dependencies = {name: re.findall(r'"(TextMouth\w+)",', self.block(text, name))
                        for name in ("TextMouthBase", "TextMouthParsers", "TextMouthFeeds", "TextMouthSearch")}
        self.assertEqual(dependencies, {"TextMouthBase": [], "TextMouthParsers": ["TextMouthBase"],
                                        "TextMouthFeeds": ["TextMouthBase", "TextMouthParsers"],
                                        "TextMouthSearch": ["TextMouthBase", "TextMouthParsers"]})
        self.assertIn('"SwiftSoup",', self.block(text, "TextMouthParsers"), "a module links what the app links")

    def test_a_module_makes_an_interpolation_by_reflection_an_error_and_the_app_and_tests_do_not(self):
        """The libraries' guard (project.yml's template, `-Werror DeprecatedDeclaration` in Debug): the probe's module
        targets carry it as Xcode's do, so a library that prints a value by reflection fails the type-check; the app
        and the tests, which keep their reflection metadata and print by reflection on purpose, do not."""
        self.add_modules()
        text = self.package()
        for name in ("TextMouthBase", "TextMouthParsers", "TextMouthFeeds", "TextMouthSearch"):
            target = text.split(f'name: "{name}"', 1)[1].split("),", 1)[0]
            self.assertIn('"-Werror", "DeprecatedDeclaration"', target, name)
        self.assertNotIn("DeprecatedDeclaration", text.split('name: "TextMouth",', 1)[1])

    def test_a_module_leaves_out_its_folder_for_the_other_platform(self):
        self.add_modules()
        self.assertIn('exclude: ["iOS"]', self.block(self.package("macos"), "TextMouthParsers"))
        self.assertIn("exclude: []", self.block(self.package("macos"), "TextMouthBase"))

    def test_a_module_inside_another_is_left_out_of_it_with_its_platform_folder(self):
        conf = "TextMouth/Base\nTextMouth/Parsers\nTextMouth/Parsers/Archives\n"
        self.add_modules(conf=conf, targets="  TextMouthBase:\n  TextMouthParsers:\n  TextMouthArchives:\n")
        (self.repo / "TextMouth/Parsers/Archives/iOS").mkdir(parents=True)
        (self.repo / "TextMouth/Parsers/Archives/A.swift").write_text("// archives\n")
        (self.repo / "TextMouth/Parsers/Archives/iOS/AI.swift").write_text("// the iPhone's archives\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "a module inside a module")
        self.commit = self.git("rev-parse", "HEAD")
        text = self.package("macos")
        self.assertIn('exclude: ["iOS", "Archives"]', self.block(text, "TextMouthParsers"))
        self.assertIn('exclude: ["iOS"]', self.block(text, "TextMouthArchives"))
        # The app leaves out the outer folder alone, which holds the inner one.
        self.assertRegex(self.block(text, "TextMouth"), r'exclude: \[[^\]]*"Base", "Parsers"\]')

    def test_a_module_of_several_folders_takes_those_the_platform_compiles_under_their_parent(self):
        """modcore's Parsers (#7680): its folder, Phone/Parsers on both builds, and Platform/iOS/Parsers on the iPhone;
        a joined folder the tree lacks yet is left out, and a module of one folder keeps its folder as its path."""
        conf = ("TextMouth/Base\nTextMouth/Parsers + TextMouth/Phone/Parsers + TextMouth/Platform/iOS/Parsers"
                " + TextMouth/Later/Parsers\n")
        self.add_modules(conf=conf, targets="  TextMouthBase:\n  TextMouthBase_iOS:\n  TextMouthParsers:\n"
                                            "  TextMouthParsers_iOS:\n")
        for name in ("TextMouth/Phone/Parsers/R.swift", "TextMouth/Phone/Parsers/iOS/RI.swift",
                     "TextMouth/Platform/iOS/Parsers/X.swift"):
            (self.repo / name).parent.mkdir(parents=True, exist_ok=True)
            (self.repo / name).write_text("// joined to Parsers\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "a module of several folders")
        self.commit = self.git("rev-parse", "HEAD")
        mac = self.package("macos", tests=False)
        parsers = self.block(mac, "TextMouthParsers")
        self.assertIn('path: "TextMouth",', parsers)
        self.assertIn('exclude: ["Parsers/iOS", "Phone/Parsers/iOS"],', parsers)
        self.assertIn('sources: ["Parsers", "Phone/Parsers"],', parsers)
        self.assertIn("the module of TextMouth/Parsers + TextMouth/Phone/Parsers (FR76)", mac)
        self.assertRegex(self.block(mac, "TextMouth"), r'exclude: \[[^\]]*"Platform/iOS", "Base", "Parsers", "Phone/Parsers"\]')
        self.assertNotIn("Platform/iOS/Parsers", mac)
        self.assertNotIn("Later", mac)
        self.assertNotIn("sources:", self.block(mac, "TextMouthBase"))
        ios = self.package("ios", tests=False)
        parsers = self.block(ios, "TextMouthParsers")
        self.assertIn('path: "TextMouth",', parsers)
        self.assertIn("exclude: [],", parsers)
        self.assertIn('sources: ["Parsers", "Phone/Parsers", "Platform/iOS/Parsers"],', parsers)
        self.assertRegex(self.block(ios, "TextMouth"),
                         r'exclude: \[[^\]]*"Base", "Parsers", "Phone/Parsers", "Platform/iOS/Parsers"\]')

    def test_the_host_free_tests_are_a_target_on_the_modules_and_never_on_the_app(self):
        self.add_modules()
        text = self.package("macos", tests=True)
        self.assertEqual(typecheck.test_targets("mac", self.src), [typecheck.TEST_TARGET, typecheck.MODULE_TEST_TARGET])
        host_free = self.block(text, typecheck.MODULE_TEST_TARGET)
        self.assertNotIn('"TextMouth",', host_free)
        self.assertIn('"TextMouthParsers",', host_free)
        self.assertTrue((self.src / typecheck.MODULE_TEST_TARGET / "HostFreeTests.swift").exists())
        # A hosted support file the bundle lists by path is copied into its folder too, so both bundles compile it.
        self.assertEqual(typecheck.test_folders(self.repo, self.commit, "mac")[1],
                         (typecheck.MODULE_TEST_TARGET, typecheck.MODULE_LISTED_FOLDER, ["TextMouthProductionTests/FirstTests.swift"]))
        self.assertTrue((self.src / typecheck.MODULE_LISTED_FOLDER / "FirstTests.swift").exists())
        self.assertTrue((self.src / typecheck.TEST_TARGET / "FirstTests.swift").exists())

    def test_the_host_free_tests_wait_for_their_folder_and_for_the_macs_tests(self):
        self.add_modules(host_free=False)
        self.assertNotIn(typecheck.MODULE_TEST_TARGET, self.package("macos", tests=True))
        self.add_modules()
        for platform, tests in (("macos", False), ("ios", "ios"), ("ios", "census")):
            self.assertNotIn(typecheck.MODULE_TEST_TARGET, self.package(platform, tests), (platform, tests))
            self.assertFalse((self.src / typecheck.MODULE_TEST_TARGET).exists(), (platform, tests))
        # Only the Mac's tests build it, even from a copy that holds its folder (an iPhone test file listed from it).
        (self.src / typecheck.MODULE_TEST_TARGET).mkdir(exist_ok=True)
        self.assertEqual(typecheck.test_targets("census", self.src), [typecheck.TEST_TARGET])
        self.assertEqual(typecheck.test_targets("ios", self.src), [typecheck.IOS_TEST_TARGET, typecheck.IOS_UI_TEST_TARGET])

    def test_a_module_the_tests_import_is_no_module_the_census_asks_the_sdk_about(self):
        (self.src / typecheck.TEST_TARGET).mkdir(parents=True)
        (self.src / typecheck.TEST_TARGET / "ATests.swift").write_text(
            "import XCTest\n@testable import TextMouthParsers\n@testable import TextMouth\n")
        modules = [typecheck.Module("TextMouthParsers", ("TextMouth/Parsers",), 2)]
        with mock.patch.object(typecheck.subprocess, "run", side_effect=AssertionError("the SDK was asked")):
            self.assertEqual(typecheck.unavailable_imports(self.src, "/sdk", "26.0", lambda text: None, modules), {})


# A link failure as the linker and SwiftPM's older native build system print it (the case of b48check's run of December 8:
# the host-free bundle named two helpers of the app that its fixtures file now used). None names a source file, so no
# compile error is among them. SWIFT_BUILD_LINK_FAILURE below is the same failure as Xcode 27.2's SwiftPM prints it.
LINK_FAILURE_LOG = """\
[41/42] Compiling TextMouthModuleTests AudioTestFixtures.swift
Undefined symbols for architecture arm64:
  "_$s9TextMouth18AudioEngineServiceC4shared_WZ", referenced from:
      _$s21TextMouthModuleTests17makeEngineFixtureyyF in AudioTestFixtures.swift.o
  "_$s9TextMouth13SpeechServiceCMa", referenced from:
      _$s21TextMouthModuleTests18makeSpeechFixtureyyF in AudioTestFixtures.swift.o
ld: symbol(s) not found for architecture arm64
clang: error: linker command failed with exit code 1 (use -v to see invocation)
error: link command failed with exit code 1 (use -v to see invocation)
"""
HOSTED_CLEAN = "Build of target: 'TextMouthProductionTests' complete! (1s)\n"
MODULE_CLEAN = "Build of target: 'TextMouthModuleTests' complete! (1s)\n"

# What Xcode 27.2's SwiftPM prints for `swift build --target X`: its Swift Build system builds the target with its product,
# so a test bundle is linked (its "-product" step). The shapes are those of a small probe package built on December 17,
# 2026 (TL52 check), with the names and paths made up; the progress lines hold thin spaces, as SwiftPM writes them.
# A build that finished ends "Build complete!", whichever target it built.
SWIFT_BUILD_CLEAN = "Building for debugging...\n[1180\u2009/\u20091184] TextMouthModuleTests-product\nBuild complete! (95.12 sec)\n"
# TL83's diagnostic has no source location. Swift Build follows it with the failed step and its own verdict.
STALE_MODULE = ("<unknown>:0: error: file '/work/src/TextMouthFFmpegSession.h' has been modified since the module file "
                "'/work/spm/out/Intermediates.noindex/SwiftExplicitPrecompiledModules/Session.pcm' was built: "
                "size changed from expected 7272 to 6712")
FAILED_STEP = ("error: SwiftCompile normal arm64 failed with a nonzero exit code. Command line:     cd /work/src\n"
               "error: Build failed\n")
MISSING_MODULE = "/sdk/stddef.h:89:2: fatal error: module file '/work/spm/Builtin.pcm' not found"
MISSING_SCAN = ("error: Failed to query serialized dependencies at '/work/spm/cmark.scan' with timestamp <unknown>; "
                "No such file or directory (2)")
# A bundle that does not link: the linker's lines (the first of its output, and clang's, under the package and the
# step), Swift Build's line about the step with the whole link command, then "error: Build failed", and no "Build complete!".
SWIFT_BUILD_LINK_FAILURE = """\
Building for debugging...
[1180\u2009/\u20091184] TextMouthModuleTests-product
/work/src/Package.swift: TextMouthModuleTests-product: ld: warning: Could not parse or use implicit file \
'/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/\
SwiftUICore.framework/Versions/A/SwiftUICore.tbd': cannot link directly with 'SwiftUICore' because product being built \
is not an allowed client of it
Undefined symbols for architecture arm64:
  "TextMouth.AudioEngineService.setVolume(Swift.Float) -> ()", referenced from:
      TextMouthModuleTests.settleFixture() -> () in AudioTestFixtures.o
ld: symbol(s) not found for architecture arm64
/work/src/Package.swift: TextMouthModuleTests-product: clang: error: linker command failed with exit code 1 (use -v to \
see invocation)
error: Ld /work/spm/out/Products/Debug/TextMouthModuleTests.xctest/Contents/MacOS/TextMouthModuleTests normal failed with \
a nonzero exit code. Command line:     cd /work/src
    /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -Xlinker -reproducible \
-Xlinker -bundle -o /work/spm/out/Products/Debug/TextMouthModuleTests.xctest/Contents/MacOS/TextMouthModuleTests
error: Build failed
"""
# A build stopped before any compile by an import no target provides: Swift Build writes the error in a form of its own
# ("error: <file>:L:C message"), then "error: Build failed".
SWIFT_BUILD_UNRESOLVED_IMPORT = """\
Building for debugging...
error: /work/src/TextMouthModuleTests/ProbeTests.swift:3:8 unable to resolve module dependency: 'NoSuchModule'
error: SwiftDriver TextMouthModuleTests normal arm64 com.apple.xcode.tools.swift.compiler failed with a nonzero exit \
code. Command line:     cd /work/src
    builtin-SwiftDriver -- /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc \
-parse-as-library -module-name TextMouthModuleTests -Onone
error: Build failed
"""
# A build stopped before any compile by two files of one name in one target (a file project.yml lists for the target,
# copied beside the target's own file of that name): the error names no place in a file, so no error is recognized.
SWIFT_BUILD_FILENAME_TWICE = """\
Building for debugging...
error: filename "AudioTestFixtures.swift" used twice: \
'/work/src/TextMouthModuleTests/_ListedInProjectYml/AudioTestFixtures.swift' and \
'/work/src/TextMouthModuleTests/AudioTestFixtures.swift'
error: SwiftDriver TextMouthModuleTests normal arm64 com.apple.xcode.tools.swift.compiler failed with a nonzero exit \
code. Command line:     cd /work/src
    builtin-SwiftDriver -- /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc \
-parse-as-library -module-name TextMouthModuleTests -Onone
error: Build failed
"""


class SummaryTests(TypecheckTestsCase):
    """Errors and warnings in the tests' files, as the summary reports them."""

    def summarize(self, log_lines, tests=True):
        """Summarizes a made-up build log; returns (summary text, error count, errors.txt text)."""
        out = self.folder / "out"
        log = "\n".join(log_lines) + "\n"
        summary, count, _, _ = typecheck.summarize(log, self.src, "# header", out, tests)
        return summary, count, (out / "errors.txt").read_text()

    def line(self, relative, kind, message, number=7):
        """A compiler diagnostic for a file of the copy."""
        return f"{self.src / relative}:{number}:3: {kind}: {message}"

    def test_an_error_in_a_listed_file_is_reported_under_its_repository_path(self):
        summary, count, errors = self.summarize([
            self.line(f"{typecheck.LISTED_TESTS_FOLDER}/ListedA.swift", "error", "oops")])
        self.assertEqual(count, 1)
        self.assertEqual(errors, "TextMouthTests/Sources/Tests/ListedA.swift:7:3: error: oops\n")
        self.assertIn("Errors in the app and its tests: **1**", summary)

    def test_an_error_in_the_target_folder_is_reported_under_its_path(self):
        _, _, errors = self.summarize([self.line("TextMouthProductionTests/FirstTests.swift", "error", "oops", 713)])
        self.assertEqual(errors, "TextMouthProductionTests/FirstTests.swift:713:3: error: oops\n")

    def test_a_colored_error_is_reported_as_its_plain_line(self):
        # Xcode 27's compiler colors each diagnostic and links it to its documentation, even in a log file.
        colored = (f"{self.src / 'TextMouthProductionTests/FirstTests.swift'}:24:50: \x1b[1;31merror: \x1b[1;39m"
                   "too complex \x1b]8;;https://docs.swift.org/x\x1b\\[#Complex]\x1b]8;;\x1b\\\x1b[0;0m")
        summary, count, errors = self.summarize([colored])
        self.assertEqual(count, 1)
        self.assertEqual(errors, "TextMouthProductionTests/FirstTests.swift:24:50: error: too complex [#Complex]\n")
        self.assertIn("Errors in the app and its tests: **1**", summary)

    def test_terminal_escapes_are_removed_and_plain_text_is_kept(self):
        self.assertEqual(typecheck.without_terminal_escapes("\x1b[0;36m24 |\x1b[0;0m let a\x1b]8;;u\x07b\x1b]8;;\x07"), "24 | let ab")
        self.assertEqual(typecheck.without_terminal_escapes("/a.swift:1:2: error: plain"), "/a.swift:1:2: error: plain")

    def test_two_errors_in_two_files_are_both_counted(self):
        _, count, _ = self.summarize([
            self.line("TextMouthProductionTests/FirstTests.swift", "error", "a", 713),
            self.line(f"{typecheck.LISTED_TESTS_FOLDER}/ListedB.swift", "error", "b", 256)])
        self.assertEqual(count, 2)

    def test_an_error_in_an_interface_test_is_reported_under_its_path(self):
        _, count, errors = self.summarize([
            self.line("TextMouthiOSUITests/LibraryUITests.swift", "error", "cannot find 'x' in scope", 42)])
        self.assertEqual(count, 1)
        self.assertEqual(errors, "TextMouthiOSUITests/LibraryUITests.swift:42:3: error: cannot find 'x' in scope\n")

    def test_fatal_errors_and_modulemap_errors_are_reported(self):
        # Clang 21 reports missing headers as "fatal error:" and module map problems in "module.modulemap" (TL74).
        summary, count, errors = self.summarize([
            f"{self.src / 'TextMouthBraille/TextMouthBrailleLibrary.c'}:12:10: fatal error: 'missing.h' file not found",
            f"{self.src / 'TextMouthBraille/include/module.modulemap'}:3:12: error: header 'missing.h' not found",
        ])
        self.assertEqual(count, 2)
        self.assertIn("TextMouthBraille/TextMouthBrailleLibrary.c:12:10: error: 'missing.h' file not found", errors)
        self.assertIn("TextMouthBraille/include/module.modulemap:3:12: error: header 'missing.h' not found", errors)
        self.assertIn("Errors in the app and its tests: **2**", summary)

    def test_two_builds_succeed_only_when_both_finished(self):
        one = "Build of target: 'TextMouthiOSTests' complete! (1.00s)"
        two = "Build of target: 'TextMouthiOSUITests' complete! (1.00s)"
        out = self.folder / "out"
        for log, builds, wanted in ((f"{one}\n{two}\n", 2, True), (f"{one}\n[1/2] Compiling\n", 2, False),
                                    (f"{one}\n", 1, True)):
            _, _, _, succeeded = typecheck.summarize(log, self.src, "# header", out, True, builds=builds)
            self.assertEqual(succeeded, wanted, (log, builds))

    def test_a_warning_in_a_test_file_counts_and_one_in_vendored_code_does_not(self):
        summary, count, _ = self.summarize([
            self.line("TextMouthProductionTests/FirstTests.swift", "warning", "w"),
            self.line("Vendor/lame/x.c", "warning", "hidden")])
        self.assertEqual(count, 0)
        self.assertIn("Warnings in the app and its tests: 1", summary)

    def test_a_warning_in_the_host_free_bundles_own_file_counts(self):
        # make check fails on any Swift warning in the tests (TL56), those of the host-free bundle's own files too.
        summary, count, _ = self.summarize([self.line(f"{typecheck.MODULE_TEST_TARGET}/HostFreeTests.swift", "warning", "w")])
        self.assertIn("Warnings in the app and its tests: 1", summary)
        self.assertEqual((self.folder / "out" / "warnings.txt").read_text(),
                         f"{typecheck.MODULE_TEST_TARGET}/HostFreeTests.swift:7:3: warning: w\n")

    def test_a_mac_check_that_lists_a_warning_says_any_swift_warning_fails_make_check_and_the_train(self):
        # TL56: make check and the build train fail on any Swift warning, so the summary says so above the list.
        log = self.line("TextMouthProductionTests/FirstTests.swift", "warning", "variable 'x' was never mutated") + "\n"
        summary, *_ = typecheck.summarize(log, self.src, "# header", self.folder / "out", True, platform="macos")
        self.assertIn(f"## Warnings\n\n{typecheck.MAC_WARNINGS_FAIL}\n\n"
                      "- TextMouthProductionTests/FirstTests.swift:7: variable 'x' was never mutated\n", summary)
        self.assertIn("Any Swift warning fails make check and the build train", summary)

    def test_an_iphone_checks_warnings_and_a_mac_check_without_one_do_not_say_it(self):
        # Neither gate reads the iPhone build's warnings; a Mac check with no warning lists none to speak of.
        log = self.line("TextMouthProductionTests/FirstTests.swift", "warning", "deprecated in iOS 18.0") + "\n"
        iphone, *_ = typecheck.summarize(log, self.src, "# header", self.folder / "out", True, platform="ios")
        self.assertIn("## Warnings", iphone)
        self.assertNotIn(typecheck.MAC_WARNINGS_FAIL, iphone)
        clean, *_ = typecheck.summarize("Build complete! (1.0s)\n", self.src, "# header", self.folder / "out", True,
                                        platform="macos")
        self.assertNotIn(typecheck.MAC_WARNINGS_FAIL, clean)

    def test_a_clean_build_of_the_test_target_alone_succeeds(self):
        summary, count, _ = self.summarize(["Build of target: 'TextMouthProductionTests' complete! (1.00s)"])
        self.assertEqual(count, 0)
        self.assertIn("BUILD SUCCEEDED", summary)

    def test_a_build_that_neither_finished_nor_named_an_error_does_not_succeed(self):
        summary, count, _ = self.summarize(["[3/9] Compiling TextMouth A.swift"])
        self.assertIn("FAILED", summary)

    def test_a_clean_build_succeeds(self):
        summary, count, _ = self.summarize(["Build complete! (1.0s)"])
        self.assertEqual(count, 0)
        self.assertIn("BUILD SUCCEEDED", summary)
        self.assertIn("- Link: ok\n", summary)

    def marked(self, *builds):
        """A log of builds as main() writes it: each (target, text) under its mark."""
        return "".join(typecheck.marked_log(["swift", "build", "--target", name], text) + "\n" for name, text in builds)

    def summary_of(self, log, builds=2):
        """Summarizes `log`; returns (summary text, error count, link failed, build succeeded)."""
        return typecheck.summarize(log, self.src, "# header", self.folder / "out", True, builds=builds, platform="macos")

    def test_a_link_failure_with_no_compile_error_fails_the_run_and_names_the_bundle(self):
        # TL52: the bundle that did not link printed 0 errors and passed.
        log = self.marked(("TextMouthProductionTests", HOSTED_CLEAN), ("TextMouthModuleTests", LINK_FAILURE_LOG))
        summary, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (0, True, False))
        self.assertIn("- Result: FAILED", summary)
        self.assertIn("- Link: FAILED in TextMouthModuleTests\n", summary)
        self.assertIn("- TextMouthProductionTests: no linker error\n", summary)
        self.assertIn("- TextMouthModuleTests: link FAILED (2 undefined symbols)\n", summary)
        # The linker's own lines and its first undefined symbols, under the bundle's name.
        self.assertIn("### TextMouthModuleTests\n\nThe first 2 of 2 undefined symbols:\n\n"
                      "- `_$s9TextMouth18AudioEngineServiceC4shared_WZ`\n- `_$s9TextMouth13SpeechServiceCMa`\n", summary)
        self.assertIn("    ld: symbol(s) not found for architecture arm64\n", summary)
        self.assertNotIn("### TextMouthProductionTests", summary)

    def test_a_link_failure_fails_the_run_even_when_every_build_printed_complete(self):
        # The linker's lines fail a build whatever else its log says, a line of success included.
        log = self.marked(("TextMouthProductionTests", HOSTED_CLEAN), ("TextMouthModuleTests", MODULE_CLEAN + LINK_FAILURE_LOG))
        _, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (0, True, False))

    def test_a_log_without_marks_that_fails_to_link_fails_too(self):
        summary, _, link_failed, succeeded = self.summary_of("Build complete! (1s)\n" + LINK_FAILURE_LOG, builds=1)
        self.assertEqual((link_failed, succeeded), (True, False))
        self.assertIn("- Link: FAILED in the build\n", summary)

    def test_clean_builds_that_link_succeed_and_say_so_for_each_build(self):
        log = self.marked(("TextMouthProductionTests", HOSTED_CLEAN), ("TextMouthModuleTests", MODULE_CLEAN))
        summary, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (0, False, True))
        self.assertIn("- Link: ok in TextMouthProductionTests, TextMouthModuleTests\n", summary)
        self.assertIn("- TextMouthModuleTests: no linker error\n", summary)
        self.assertNotIn("## Linker", summary)
        self.assertNotIn("not linked", summary)

    def test_a_compile_error_says_the_link_was_not_reached_and_still_fails(self):
        error = self.line("TextMouthProductionTests/FirstTests.swift", "error", "oops", 713)
        log = self.marked(("TextMouthProductionTests", error + "\n"), ("TextMouthModuleTests", MODULE_CLEAN))
        summary, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (1, False, False))
        self.assertIn("- Link: not reached in TextMouthProductionTests\n", summary)
        self.assertIn("- TextMouthProductionTests: link not reached (a compile error stopped the build first)\n", summary)

    def test_a_compile_error_in_one_bundle_and_a_link_failure_in_another_are_both_reported(self):
        error = self.line("TextMouthProductionTests/FirstTests.swift", "error", "oops", 713)
        log = self.marked(("TextMouthProductionTests", error + "\n"), ("TextMouthModuleTests", LINK_FAILURE_LOG))
        summary, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (1, True, False))
        self.assertIn("- Link: FAILED in TextMouthModuleTests\n", summary)
        self.assertIn("## Errors by file", summary)

    def test_only_the_first_undefined_symbols_are_listed_but_all_are_counted(self):
        symbols = "".join(f'  "_sym{n}", referenced from:\n      _user in A.o\n' for n in range(8))
        summary, *_ = self.summary_of(self.marked(("TextMouthModuleTests", f"Undefined symbols for architecture arm64:\n{symbols}"
                                                   "ld: symbol(s) not found for architecture arm64\n")), builds=1)
        self.assertIn(f"The first {typecheck.SYMBOLS_SHOWN} of 8 undefined symbols:", summary)
        self.assertIn("link FAILED (8 undefined symbols)", summary)
        self.assertIn("- `_sym4`\n", summary)
        self.assertNotIn("_sym5", summary)

    def test_a_build_that_never_finished_is_unknown_not_ok(self):
        # Whichever line of success the other build printed: Xcode 27.2's SwiftPM ends every build "Build complete!".
        for clean in (HOSTED_CLEAN, SWIFT_BUILD_CLEAN):
            with self.subTest(clean=clean):
                log = self.marked(("TextMouthProductionTests", clean), ("TextMouthModuleTests", "[3/9] Compiling A.swift\n"))
                summary, _, link_failed, succeeded = self.summary_of(log)
                self.assertEqual((link_failed, succeeded), (False, False))
                self.assertIn("- Result: FAILED", summary)
                self.assertIn("- Link: unknown in TextMouthModuleTests\n", summary)

    def test_on_xcode_27_a_bundle_that_fails_to_link_beside_one_that_finished_fails_the_run(self):
        # TL52 as Xcode 27.2's SwiftPM prints it: the hosted bundle's build ends "Build complete!", which once passed the
        # whole run, and the host-free bundle's link fails with no compile error.
        log = self.marked(("TextMouthProductionTests", SWIFT_BUILD_CLEAN), ("TextMouthModuleTests", SWIFT_BUILD_LINK_FAILURE))
        summary, count, link_failed, succeeded = self.summary_of(log)
        self.assertEqual((count, link_failed, succeeded), (0, True, False))
        self.assertIn("- Link: FAILED in TextMouthModuleTests\n", summary)
        self.assertIn("- TextMouthModuleTests: link FAILED (1 undefined symbol)\n", summary)
        self.assertIn("- `TextMouth.AudioEngineService.setVolume(Swift.Float) -> ()`\n", summary)
        self.assertIn("    ld: symbol(s) not found for architecture arm64\n", summary)
        # A warning of the linker is no failure, and Swift Build's line about the step, with the whole link command, is left out.
        self.assertNotIn("SwiftUICore", summary)
        self.assertNotIn("error: Ld ", summary)

    def test_on_xcode_27_a_build_stopped_by_an_error_not_recognized_fails_the_run_beside_one_that_finished(self):
        # Two files of one name stop a build with an error that names no place in a file, while the other build's
        # "Build complete!" once passed the whole run. The stopped build's own last lines say why, wherever it came.
        for first, second, stopped in ((SWIFT_BUILD_CLEAN, SWIFT_BUILD_FILENAME_TWICE, "TextMouthModuleTests"),
                                       (SWIFT_BUILD_FILENAME_TWICE, SWIFT_BUILD_CLEAN, "TextMouthProductionTests")):
            with self.subTest(stopped=stopped):
                log = self.marked(("TextMouthProductionTests", first), ("TextMouthModuleTests", second))
                summary, count, link_failed, succeeded = self.summary_of(log)
                self.assertEqual((count, link_failed, succeeded), (0, False, False))
                self.assertIn("- Result: FAILED", summary)
                self.assertIn(f"- Link: unknown in {stopped}\n", summary)
                self.assertIn(f"- {stopped}: did not finish, and no error in its log was recognized", summary)
                section = summary.split("## The last lines of each build that did not finish", 1)[1]
                self.assertIn(f"### {stopped}\n", section)
                self.assertIn('error: filename "AudioTestFixtures.swift" used twice', section)
                self.assertNotIn("Build complete!", section, "another build's last lines were shown")

    def test_a_stopped_builds_last_lines_are_each_cut_to_a_readable_length(self):
        # Swift Build follows a failed step with the step's whole command, one line of thousands of characters.
        command = "    builtin-SwiftDriver -- swiftc" + " -Xcc -I/work/include" * 200
        log = self.marked(("TextMouthModuleTests", f"Building for debugging...\n{command}\nerror: Build failed\n"))
        summary, *_ = self.summary_of(log, builds=1)
        shown = next(line for line in summary.splitlines() if "builtin-SwiftDriver" in line)
        self.assertEqual(shown, f"    {command[:typecheck.LAST_LINE_CHARACTERS]} …")
        self.assertIn("\n    error: Build failed\n", summary)

    def test_on_xcode_27_an_import_no_target_provides_is_an_error_in_its_file(self):
        # Swift Build finds it before any compile and writes it in a form of its own ("error: <file>:L:C message").
        unresolved = SWIFT_BUILD_UNRESOLVED_IMPORT.replace("/work/src", str(self.src))
        summary, count, link_failed, succeeded = self.summary_of(self.marked(
            ("TextMouthProductionTests", SWIFT_BUILD_CLEAN), ("TextMouthModuleTests", unresolved)))
        self.assertEqual((count, link_failed, succeeded), (1, False, False))
        self.assertEqual((self.folder / "out" / "errors.txt").read_text(),
                         "TextMouthModuleTests/ProbeTests.swift:3:8: error: unable to resolve module dependency: 'NoSuchModule'\n")
        self.assertIn("- TextMouthModuleTests: link not reached (a compile error stopped the build first)\n", summary)

    def test_a_diagnostic_in_the_build_systems_form_reads_as_the_compilers_and_other_lines_are_kept(self):
        # Swift Build writes the kind first and no colon after the column; DIAGNOSTIC reads the compiler's order.
        self.assertEqual(typecheck.readable_log("error: /a/B.swift:3:8 unable to resolve module dependency: 'X'\nnext\n"),
                         "/a/B.swift:3:8: error: unable to resolve module dependency: 'X'\nnext\n")
        self.assertEqual(typecheck.readable_log("\x1b[1mwarning: /a/B.swift:1:2 odd\x1b[0m"), "/a/B.swift:1:2: warning: odd")
        # Lines that name no place in a file stay as they are.
        for line in ("error: Ld /a/B.xctest/B normal failed", "error: Build failed",
                     "error: filename \"B.swift\" used twice: '/a/B.swift' and '/b/B.swift'", "/a/B.swift:3:8: error: kept"):
            self.assertEqual(typecheck.readable_log(line), line)

    def test_a_census_names_the_test_file_whose_import_no_target_provides(self):
        # The census leaves out each file its build's errors name, so it must read Swift Build's form too.
        unresolved = f"error: {self.src / typecheck.TEST_TARGET / 'Power.swift'}:3:8 unable to resolve module dependency: 'IOKit'\n"
        found, elsewhere = typecheck.errors_by_test_file(unresolved, self.src, typecheck.TEST_TARGET)
        self.assertEqual((found, elsewhere), ({"Power.swift": ["unable to resolve module dependency: 'IOKit'"]}, 0))

    def test_a_log_without_marks_needs_a_line_of_success_for_each_of_its_builds(self):
        # A caller that writes no marks hands over one text for all of its builds.
        for log, builds, wanted in ((SWIFT_BUILD_CLEAN * 2, 2, True), (SWIFT_BUILD_CLEAN + SWIFT_BUILD_FILENAME_TWICE, 2, False),
                                    (SWIFT_BUILD_CLEAN, 1, True)):
            with self.subTest(builds=builds, wanted=wanted):
                summary, _, _, succeeded = self.summary_of(log, builds=builds)
                self.assertEqual(succeeded, wanted)
                self.assertEqual("## The last lines of each build that did not finish" in summary, not wanted)

    def test_marked_log_names_the_target_or_the_whole_package(self):
        self.assertEqual(typecheck.marked_log(["swift", "build", "--target", "X", "--disable-index-store"], "log"),
                         f"{typecheck.BUILD_MARK}X\nlog")
        self.assertEqual(typecheck.marked_log(["swift", "build", "-j", "2"], "log"), f"{typecheck.BUILD_MARK}the app's package\nlog")

    def test_split_builds_gives_each_mark_its_own_text_and_an_unmarked_log_one_build(self):
        self.assertEqual(typecheck.split_builds(f"{typecheck.BUILD_MARK}A\none\n{typecheck.BUILD_MARK}B\ntwo\nthree\n"),
                         [("A", "one"), ("B", "two\nthree")])
        self.assertEqual(typecheck.split_builds("plain\nlog\n"), [(typecheck.UNNAMED_BUILD, "plain\nlog")])
        self.assertEqual(typecheck.split_builds(""), [(typecheck.UNNAMED_BUILD, "")])


class MainTests(TypecheckTestsCase):
    """main() with `swift build` stood in for."""

    def setUp(self):
        super().setUp()
        self.commands = []
        work, results = self.folder / "work-root", self.folder / "results"
        patches = [mock.patch.object(typecheck, "WORK_ROOT", work), mock.patch.object(typecheck, "RESULTS", results),
                   mock.patch.object(typecheck, "checkout_root", lambda: self.repo),
                   mock.patch.object(typecheck, "prepare_packages", lambda *a, **k: None),
                   mock.patch.object(heavy_lock, "LOCK", self.folder / "heavy-lock"),
                   mock.patch.object(heavy_lock, "FIRST", self.folder / "heavy-lock-first.json"),
                   mock.patch.object(heavy_lock, "POLL_SECONDS", 0.02),
                   mock.patch.object(typecheck, "run", self.fake_run)]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        for path in (typecheck.WORK_ROOT, typecheck.RESULTS, heavy_lock.LOCK, heavy_lock.FIRST):
            self.assertTrue(str(path).startswith(str(self.folder)), path)
        # `swift build` itself, which main() runs through typecheck.build_once.
        self.real_run = subprocess.run
        fake = mock.patch.object(typecheck, "build_once", self.fake_build)
        fake.start()
        self.addCleanup(fake.stop)
        self.lock_seen = []

    def fake_run(self, command, cwd=None, env=None, check=True):
        """The script's run() helper: xcrun is answered, git is real."""
        if command[0] == "xcrun":
            return SimpleNamespace(stdout="/sdk\n", stderr="", returncode=0)
        return self.real_run(command, cwd=cwd, env=env, capture_output=True, text=True, check=check)

    def fake_build(self, command, cwd):
        """Records the `swift build` command and the state of the lock, and succeeds."""
        self.commands.append(command)
        self.lock_seen.append(heavy_lock.LOCK.exists())
        return "Build complete! (0.1s)\n", None

    def canned_builds(self, *logs):
        """A context in which each `swift build` prints the next of `logs` (and is recorded in `self.commands`)."""
        remaining = iter(logs)

        def build(command, cwd):
            """`swift build` with the next canned log."""
            self.commands.append(command)
            return next(remaining), None
        return mock.patch.object(typecheck, "build_once", build)

    def main(self, *arguments):
        """Runs main() quietly; returns its exit status."""
        with contextlib.redirect_stdout(io.StringIO()):
            return typecheck.main(["--agent", "t", "--ref", self.commit, *arguments])

    def test_tests_mode_builds_the_tests_under_the_lock_in_a_folder_of_its_own(self):
        self.assertEqual(self.main("--platform", "macos", "--tests"), 0)
        # The test target is built with --target, which links its bundle, never with --build-tests (which cannot be
        # combined with --target).
        self.assertNotIn("--build-tests", self.commands[0])
        self.assertEqual(self.commands[0][self.commands[0].index("--target") + 1], typecheck.TEST_TARGET)
        self.assertEqual(self.lock_seen, [True], "the build ran without the heavy-work lock")
        self.assertFalse(heavy_lock.LOCK.exists(), "the lock was left held")
        self.assertTrue((typecheck.WORK_ROOT / "macos-tests" / "src" / typecheck.TEST_TARGET).is_dir())

    def test_a_build_stopped_to_protect_the_mac_exits_4_without_a_summary_and_frees_the_lock(self):
        def stopped(command, cwd):
            return "partial log\n", "stopped to protect the Mac: only 4% of memory is available"
        with mock.patch.object(typecheck, "build_once", stopped):
            self.assertEqual(self.main("--platform", "macos"), 4)
        self.assertFalse(heavy_lock.LOCK.exists(), "the lock was left held")

    def test_make_typecheck_tests_summary_says_a_warning_fails_make_check_and_the_train(self):
        # make typecheck-tests runs `--platform macos --tests`; its summary reaches the agent's terminal and summary.md.
        log = (f"{typecheck.WORK_ROOT}/macos-tests/src/{typecheck.TEST_TARGET}/FirstTests.swift:7:3: warning: "
               "variable 'x' was never mutated\nBuild complete! (0.1s)\n")
        output = io.StringIO()
        with self.canned_builds(log), contextlib.redirect_stdout(output):
            status = typecheck.main(["--agent", "t", "--ref", self.commit, "--platform", "macos", "--tests"])
        self.assertEqual(status, 0, "a warning is no error to the check itself")
        self.assertIn(typecheck.MAC_WARNINGS_FAIL, output.getvalue())
        self.assertIn(typecheck.MAC_WARNINGS_FAIL, next(typecheck.RESULTS.glob("*/summary.md")).read_text())

    def test_the_plain_mac_check_does_not_build_the_tests(self):
        self.assertEqual(self.main("--platform", "macos"), 0)
        self.assertNotIn("--target", self.commands[0])
        self.assertFalse((typecheck.WORK_ROOT / "macos" / "src" / typecheck.TEST_TARGET).exists())

    def test_the_iphone_tests_build_the_iphone_target_under_the_lock_in_a_folder_of_their_own(self):
        self.assertEqual(self.main("--platform", "ios", "--tests"), 0)
        # Two builds, the unit tests' and then the interface tests', both for the iPhone and both under the one lock.
        self.assertEqual([c[c.index("--target") + 1] for c in self.commands],
                         [typecheck.IOS_TEST_TARGET, typecheck.IOS_UI_TEST_TARGET])
        self.assertTrue(all("--triple" in c for c in self.commands))
        self.assertEqual(self.lock_seen, [True, True])
        self.assertTrue((typecheck.WORK_ROOT / "ios-tests" / "src" / typecheck.IOS_UI_TEST_TARGET).is_dir())
        self.assertTrue((typecheck.WORK_ROOT / "ios-tests" / "src" / typecheck.IOS_TEST_TARGET / "_SharedWithTheMac").is_dir())

    def test_a_stale_iphone_module_retries_only_its_target_from_empty_caches(self):
        """The second try sees empty caches under the same lock, and the interface tests still get their own build."""
        scratch = typecheck.WORK_ROOT / "ios-tests" / "spm"
        intermediates = scratch / "out/Intermediates.noindex"
        caches = [scratch / "ModuleCache.noindex", scratch / "SDKStatCaches.noindex",
                  intermediates / "SwiftExplicitPrecompiledModules", intermediates / "ExplicitPrecompiledModules",
                  intermediates / "PrecompiledHeaders"]
        product = scratch / "out/Products"
        for folder in [*caches, product]:
            folder.mkdir(parents=True)
            (folder / "probe").touch()

        def build(command, cwd):
            """The first build hits a newer ref's precompiled module. Check the scratch folder before rebuilding."""
            if not self.commands:
                self.commands.append(command)
                return STALE_MODULE + "\n" + FAILED_STEP, None
            for folder in caches:
                self.assertFalse((folder / "probe").exists(), folder)
            self.assertTrue((product / "probe").exists())
            return self.fake_build(command, cwd)

        with mock.patch.object(typecheck, "build_once", build):
            self.assertEqual(self.main("--platform", "ios", "--tests", "--quiet"), 0)
        self.assertEqual([c[c.index("--target") + 1] for c in self.commands],
                         [typecheck.IOS_TEST_TARGET, typecheck.IOS_TEST_TARGET, typecheck.IOS_UI_TEST_TARGET])
        self.assertEqual(self.lock_seen, [True, True])
        out = next(typecheck.RESULTS.iterdir())
        summary = (out / "summary.md").read_text()
        self.assertIn("Retried TextMouthiOSTests once", summary)
        self.assertIn("has been modified since the module file", summary)
        self.assertNotIn(STALE_MODULE, (out / "build.log").read_text())

    def test_a_retry_never_empties_another_build_through_a_link(self):
        """Even a link above the cache must keep its destination intact."""
        scratch = typecheck.WORK_ROOT / "ios/spm"
        scratch.mkdir(parents=True)
        elsewhere = self.folder / "other-build"
        cache = elsewhere / "Intermediates.noindex/SwiftExplicitPrecompiledModules"
        cache.mkdir(parents=True)
        (scratch / "out").symlink_to(elsewhere)
        with self.canned_builds(STALE_MODULE, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios"), 0)
        self.assertTrue(cache.is_dir())

    def test_a_second_cache_failure_reports_its_full_line_and_stops(self):
        """Keep the retry's diagnostic even when the log's last lines no longer include it."""
        for first, last in ((MISSING_MODULE, STALE_MODULE), (MISSING_SCAN, MISSING_MODULE), (STALE_MODULE, MISSING_SCAN)):
            with self.subTest(first=first):
                log = last + "\n" + "another step\n" * typecheck.LAST_LINES_SHOWN + FAILED_STEP
                with self.canned_builds(first, log, SWIFT_BUILD_CLEAN):
                    self.assertEqual(self.main("--platform", "ios"), 1)
                self.assertEqual(len(self.commands), 2)
                self.commands.clear()
                summary = max(typecheck.RESULTS.glob("*/summary.md")).read_text()
                self.assertIn(last, summary)
                self.assertNotIn(first, summary)
                self.assertNotIn("no error in its log was recognized", summary)

    def test_a_located_cache_failure_does_not_blame_or_exclude_a_test_file(self):
        """A census must stop on a persistent cache error without identifying the named test as broken."""
        src = typecheck.WORK_ROOT / "ios-tests-census/src"
        error = f"{src}/{typecheck.TEST_TARGET}/FirstTests.swift:7:2: error: module file 'Session.pcm' not found"
        with self.canned_builds(STALE_MODULE, error, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios", "--tests-census"), 1)
        out = next(typecheck.RESULTS.iterdir())
        self.assertEqual(len(self.commands), 2)
        self.assertIn(error, (out / "summary.md").read_text())
        self.assertEqual((out / "errors.txt").read_text(), "")
        self.assertEqual(json.loads((out / "census.json").read_text())["skipped"], {})

    def test_a_mixed_census_build_reports_the_retry_and_keeps_the_test(self):
        """The census counts one round with all files when a cache retry clears a test's apparent source error."""
        test = typecheck.WORK_ROOT / "ios-tests-census/src" / typecheck.TEST_TARGET / "FirstTests.swift"
        mixed = f"{MISSING_SCAN}\n{test}:7:2: error: cannot find 'helper' in scope\n{FAILED_STEP}"
        with self.canned_builds(mixed, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios", "--tests-census", "--quiet"), 0)
        out = next(typecheck.RESULTS.iterdir())
        census = json.loads((out / "census.json").read_text())
        self.assertEqual(census["rounds"], [{}])
        self.assertEqual(census["skipped"], {})
        self.assertIn("FirstTests.swift", census["compiles"])
        summary = (out / "summary.md").read_text()
        self.assertIn(f"Retried {typecheck.TEST_TARGET} once", summary)
        self.assertIn(typecheck.runner_module_cache.MISSING_SCAN_MARKER, summary)

    def check_compile_error(self, *before):
        """A real error ends this target's build. An unwanted extra attempt would return a false success."""
        error = "TextMouth/Reader.swift:9:5: error: cannot find 'book' in scope"
        log = f"{typecheck.WORK_ROOT}/ios/src/{error}\n{FAILED_STEP}"
        with self.canned_builds(*before, log, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios"), 1)
        self.assertEqual(len(self.commands), len(before) + 1)
        out = next(typecheck.RESULTS.iterdir())
        self.assertEqual((out / "errors.txt").read_text(), error + "\n")
        self.assertEqual("Retried" in (out / "summary.md").read_text(), bool(before))

    def test_a_real_compile_error_is_never_retried(self):
        """A failed compiler step alone gives no reason to clear the cache."""
        self.check_compile_error()

    def test_a_stale_module_that_hides_a_function_is_retried(self):
        """TL84: the cached header lacks a function the checked ref declares. Both errors disappear together."""
        src = typecheck.WORK_ROOT / "ios-tests/src/TextMouth/Platform/iOS/Services"
        missing = f"{src}/FFmpegInProcessRun.swift:339:9: error: cannot find 'tmff_mpeg4_audio' in scope"
        with self.canned_builds(f"{missing}\n{STALE_MODULE}\n{FAILED_STEP}", SWIFT_BUILD_CLEAN, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios", "--tests"), 0)
        self.assertEqual(len(self.commands), 3)
        self.assertEqual(self.commands[0], self.commands[1])
        out = next(typecheck.RESULTS.iterdir())
        self.assertEqual((out / "errors.txt").read_text(), "")
        self.assertNotIn("tmff_mpeg4_audio", (out / "build.log").read_text())

    def test_a_retry_that_finds_a_real_compile_error_reports_it_and_stops(self):
        """Only the second attempt diagnoses the missing name."""
        self.check_compile_error(MISSING_SCAN)

    def test_a_mixed_failure_reports_only_the_second_attempts_errors(self):
        """Even linker output beside a missing module allows one retry. A source error on that retry fails the check."""
        first = f"{typecheck.WORK_ROOT}/ios/src/TextMouth/App.swift:4:1: error: no such module 'Session'"
        self.check_compile_error(f"{MISSING_MODULE}\n{first}\n{LINK_FAILURE_LOG}")
        summary = next(typecheck.RESULTS.glob("*/summary.md")).read_text()
        self.assertIn(typecheck.runner_module_cache.MISSING_MARKER, summary)
        self.assertIn("cannot find 'X' in scope", summary)
        self.assertNotIn("no such module", summary)
        self.assertNotIn("link FAILED", summary)

    def test_an_interface_test_that_does_not_compile_fails_the_run_even_when_the_unit_tests_do(self):
        """The unit tests' build is clean and the interface tests' is not: the run fails and names the file, as GitHub would."""
        bad = typecheck.WORK_ROOT / "ios-tests" / "src" / "TextMouthiOSUITests" / "LibraryUITests.swift"
        with self.canned_builds("Build of target: 'TextMouthiOSTests' complete! (1s)\n",
                                f"{bad}:9:5: error: cannot find 'nothing' in scope\n"):
            self.assertEqual(self.main("--platform", "ios", "--tests"), 1)
        errors = (next(typecheck.RESULTS.iterdir()) / "errors.txt").read_text()
        self.assertEqual(errors, "TextMouthiOSUITests/LibraryUITests.swift:9:5: error: cannot find 'nothing' in scope\n")
        self.assertEqual(len(self.commands), 2, "the interface tests were not built after the unit tests")

    def commit_host_free_bundle(self):
        """Commits the Mac's host-free test bundle (TL43): its folder, and its target, which lists a hosted file by path."""
        (self.repo / typecheck.MODULE_TEST_TARGET).mkdir()
        (self.repo / typecheck.MODULE_TEST_TARGET / "HostFreeTests.swift").write_text("import XCTest\n")
        (self.repo / "project.yml").write_text(PROJECT_YML + HOST_FREE_YML)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "the host-free bundle")
        self.commit = self.git("rev-parse", "HEAD")

    def test_the_macs_tests_build_the_host_free_bundle_second_and_name_its_listed_files_by_their_paths(self):
        self.commit_host_free_bundle()
        listed = typecheck.WORK_ROOT / "macos-tests" / "src" / typecheck.MODULE_LISTED_FOLDER / "FirstTests.swift"
        with self.canned_builds("Build of target: 'TextMouthProductionTests' complete! (1s)\n",
                                f"{listed}:9:5: error: cannot find 'AppSourceFile' in scope\n"):
            self.assertEqual(self.main("--platform", "macos", "--tests"), 1)
        self.assertEqual([c[c.index("--target") + 1] for c in self.commands],
                         [typecheck.TEST_TARGET, typecheck.MODULE_TEST_TARGET])
        errors = (next(typecheck.RESULTS.iterdir()) / "errors.txt").read_text()
        self.assertEqual(errors, "TextMouthProductionTests/FirstTests.swift:9:5: error: cannot find 'AppSourceFile' in scope\n")

    def test_the_host_free_bundles_build_must_finish_too(self):
        self.commit_host_free_bundle()
        hosted = "Build of target: 'TextMouthProductionTests' complete! (1s)\n"
        with self.canned_builds(hosted, "Build of target: 'TextMouthModuleTests' complete! (1s)\n"):
            self.assertEqual(self.main("--platform", "macos", "--tests"), 0)
        with self.canned_builds(hosted, "error: something odd\n"):
            self.assertEqual(self.main("--platform", "macos", "--tests"), 1)

    def test_a_host_free_bundle_that_fails_to_link_fails_the_run_and_the_summary_names_it(self):
        # TL52, end to end: the hosted bundle is clean, the module bundle fails to link with no compile error.
        self.commit_host_free_bundle()
        output = io.StringIO()
        with self.canned_builds(HOSTED_CLEAN, LINK_FAILURE_LOG), contextlib.redirect_stdout(output):
            status = typecheck.main(["--agent", "t", "--ref", self.commit, "--platform", "macos", "--tests"])
        self.assertEqual(status, 1)
        saved = next(typecheck.RESULTS.glob("*/summary.md")).read_text()
        for text in (output.getvalue(), saved):
            self.assertIn("- Errors in the app and its tests: **0**", text)
            self.assertIn("- Link: FAILED in TextMouthModuleTests", text)
            self.assertIn("`_$s9TextMouth13SpeechServiceCMa`", text)
        self.assertEqual(next(typecheck.RESULTS.glob("*/errors.txt")).read_text(), "")

    def test_both_macs_bundles_that_link_exit_0_and_a_compile_error_with_no_link_exits_1(self):
        self.commit_host_free_bundle()
        with self.canned_builds(HOSTED_CLEAN, MODULE_CLEAN):
            self.assertEqual(self.main("--platform", "macos", "--tests"), 0)
        listed = typecheck.WORK_ROOT / "macos-tests" / "src" / typecheck.MODULE_LISTED_FOLDER / "FirstTests.swift"
        output = io.StringIO()
        with self.canned_builds(HOSTED_CLEAN, f"{listed}:9:5: error: cannot find 'AppSourceFile' in scope\n"), \
                contextlib.redirect_stdout(output):
            status = typecheck.main(["--agent", "t", "--ref", self.commit, "--platform", "macos", "--tests"])
        self.assertEqual(status, 1)
        self.assertIn("- TextMouthModuleTests: link not reached", output.getvalue())

    def test_an_iphone_interface_test_bundle_that_fails_to_link_fails_the_run(self):
        # The iPhone's tests have the same gap closed: the second build's linker failure fails the run.
        with self.canned_builds("Build of target: 'TextMouthiOSTests' complete! (1s)\n", LINK_FAILURE_LOG):
            self.assertEqual(self.main("--platform", "ios", "--tests"), 1)
        self.assertIn("- Link: FAILED in TextMouthiOSUITests", next(typecheck.RESULTS.glob("*/summary.md")).read_text())

    def test_the_plain_check_that_fails_to_link_fails_the_run(self):
        with self.canned_builds("Build complete! (1s)\n" + LINK_FAILURE_LOG):
            self.assertEqual(self.main("--platform", "macos"), 1)

    def test_an_interface_test_build_that_never_finishes_fails_the_run(self):
        """A second build that stops with no recognizable error (a package problem) is not a pass."""
        with self.canned_builds("Build of target: 'TextMouthiOSTests' complete! (1s)\n", "error: something odd\n"):
            self.assertEqual(self.main("--platform", "ios", "--tests"), 1)

    def test_on_xcode_27_each_build_of_a_run_must_finish_on_its_own(self):
        """Xcode 27.2's SwiftPM ends every build that finished "Build complete!": one build's line passes no other build,
        on the Mac (the hosted bundle, then the host-free one) or the iPhone (the unit tests, then the interface tests)."""
        self.commit_host_free_bundle()
        for platform in ("macos", "ios"):
            for logs, wanted in (((SWIFT_BUILD_CLEAN, SWIFT_BUILD_CLEAN), 0),
                                 ((SWIFT_BUILD_CLEAN, SWIFT_BUILD_FILENAME_TWICE), 1),
                                 ((SWIFT_BUILD_FILENAME_TWICE, SWIFT_BUILD_CLEAN), 1),
                                 ((SWIFT_BUILD_CLEAN, SWIFT_BUILD_UNRESOLVED_IMPORT), 1),
                                 ((SWIFT_BUILD_CLEAN, SWIFT_BUILD_LINK_FAILURE), 1)):
                with self.subTest(platform=platform, logs=logs), self.canned_builds(*logs):
                    self.assertEqual(self.main("--platform", platform, "--tests"), wanted)
                    self.assertEqual(len(self.commands), 2)
                self.commands.clear()

    def test_on_xcode_27_a_shared_test_file_that_imports_appkit_fails_the_iphone_check_under_its_own_path(self):
        """The iPhone's unit-test build stops on the import before any compile and its interface tests' build finishes: the
        run fails, and the error is named under the Mac test file's repository path, as a compile error would be."""
        shared = typecheck.WORK_ROOT / "ios-tests" / "src" / typecheck.SHARED_TESTS_FOLDER / "FirstTests.swift"
        unresolved = f"Building for debugging...\nerror: {shared}:2:8 unable to resolve module dependency: 'AppKit'\nerror: Build failed\n"
        with self.canned_builds(unresolved, SWIFT_BUILD_CLEAN):
            self.assertEqual(self.main("--platform", "ios", "--tests"), 1)
        errors = (next(typecheck.RESULTS.iterdir()) / "errors.txt").read_text()
        self.assertEqual(errors, "TextMouthProductionTests/FirstTests.swift:2:8: error: unable to resolve module dependency: 'AppKit'\n")

    def test_a_census_that_finds_no_error_is_one_build(self):
        with mock.patch.object(typecheck, "census_report", lambda result, src: "report\n"):
            self.assertEqual(self.main("--platform", "ios", "--tests-census"), 0)
        self.assertEqual(len(self.commands), 1)
        out = next((typecheck.RESULTS).iterdir())
        self.assertEqual((out / "census.md").read_text(), "report\n")
        self.assertTrue(json.loads((out / "census.json").read_text())["ok"])

    def test_the_working_tree_run_copies_a_changed_file_a_new_one_and_leaves_out_what_git_ignores_or_lost(self):
        (self.repo / ".gitignore").write_text("Ignored.swift\n")
        (self.repo / "TextMouth" / "App.swift").write_text("// changed after the commit\n")
        (self.repo / "TextMouth" / "Brand New.swift").write_text("// not committed\n")
        (self.repo / "TextMouth" / "Ignored.swift").write_text("// ignored\n")
        (self.repo / "TextMouthBraille" / "include" / "b.h").unlink()
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(typecheck.main(["--agent", "t", "--platform", "macos", "--worktree"]), 0)
        copy = typecheck.WORK_ROOT / "macos" / "src"
        self.assertEqual((copy / "TextMouth" / "App.swift").read_text(), "// changed after the commit\n")
        self.assertEqual((copy / "TextMouth" / "Brand New.swift").read_text(), "// not committed\n")
        self.assertFalse((copy / "TextMouth" / "Ignored.swift").exists())
        self.assertFalse((copy / "TextMouthBraille" / "include" / "b.h").exists(), "a tracked file deleted on disk was copied")
        # The run is named for the commit it is on, with -wt: its results folder says so.
        self.assertIn(f"-{self.git('rev-parse', '--short', 'HEAD')}-wt-", next(typecheck.RESULTS.iterdir()).name)

    def test_the_ref_run_still_copies_the_commit_and_not_the_working_tree(self):
        (self.repo / "TextMouth" / "App.swift").write_text("// changed after the commit\n")
        (self.repo / "TextMouth" / "Brand New.swift").write_text("// not committed\n")
        self.assertEqual(self.main("--platform", "macos"), 0)
        copy = typecheck.WORK_ROOT / "macos" / "src"
        self.assertEqual((copy / "TextMouth" / "App.swift").read_text(), "// app\n")
        self.assertFalse((copy / "TextMouth" / "Brand New.swift").exists())

    def test_a_ref_and_the_working_tree_cannot_both_be_asked_for(self):
        with self.assertRaises(SystemExit) as stopped, contextlib.redirect_stderr(io.StringIO()):
            typecheck.main(["--agent", "t", "--platform", "macos", "--ref", self.commit, "--worktree"])
        self.assertEqual(stopped.exception.code, 2)

    def test_the_options_that_do_not_go_together_are_refused(self):
        for arguments in (("--platform", "macos", "--tests-census"), ("--platform", "ios", "--tests", "--census"),
                          ("--platform", "ios", "--tests", "--tests-census"), ("--platform", "macos", "--tests", "--census")):
            with self.assertRaises(SystemExit) as stopped, contextlib.redirect_stderr(io.StringIO()):
                self.main(*arguments)
            self.assertEqual(stopped.exception.code, 2)
        self.assertEqual(self.commands, [])

    def test_a_ref_that_does_not_exist_is_refused_without_building(self):
        with contextlib.redirect_stderr(io.StringIO()):
            status = typecheck.main(["--agent", "t", "--platform", "macos", "--tests", "--ref", "no-such-ref"])
        self.assertEqual(status, 2)
        self.assertEqual(self.commands, [])


class PreparePackagesTests(unittest.TestCase):
    """prepare_packages must never reuse a package copy that was cut short (TL73)."""

    def make_repo(self, path):
        """Creates a tiny git repo with one source file and returns its HEAD revision."""
        path.mkdir(parents=True)
        for args in (
            ["init", "-q"],
            ["config", "user.email", "t@example"],
            ["config", "user.name", "T"],
        ):
            subprocess.run(["git", "-C", str(path), *args], check=True)
        (path / "Package.swift").write_text("// whole package\n", encoding="utf-8")
        subprocess.run(["git", "-C", str(path), "add", "Package.swift"], check=True)
        subprocess.run(["git", "-C", str(path), "commit", "-q", "-m", "init"], check=True)
        return subprocess.run(["git", "-C", str(path), "rev-parse", "HEAD"],
                              check=True, capture_output=True, text=True).stdout.strip()

    def test_a_truncated_package_copy_with_valid_git_head_is_replaced_not_reused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            checkouts = root / "checkouts"
            pkgs = root / "pkgs"
            source = checkouts / "pkg-checkout"
            rev = self.make_repo(source)
            # Simulate an interrupted copy: .git is present (so rev-parse HEAD matches),
            # but Package.swift and the completion marker were never written.
            target = pkgs / "Pkg"
            shutil.copytree(source / ".git", target / ".git")
            self.assertEqual(typecheck.revision_of(target), rev)
            self.assertFalse((target / "Package.swift").exists())

            with mock.patch.object(typecheck, "PACKAGES", (("pkg-id", "pkg-checkout", "Pkg"),)), \
                 mock.patch.object(typecheck, "CHECKOUTS", checkouts):
                typecheck.prepare_packages(pkgs, {"pkg-id": ("https://example/pkg", rev)}, lambda _: None)
                self.assertTrue((target / "Package.swift").exists(), "truncated copy was reused")
                self.assertEqual((target / typecheck.PACKAGE_COMPLETE).read_text().strip(), rev)

                # Once whole, a second call reuses it without re-copying.
                with mock.patch.object(shutil, "copytree", side_effect=AssertionError("should reuse whole copy")):
                    typecheck.prepare_packages(pkgs, {"pkg-id": ("https://example/pkg", rev)}, lambda _: None)


if __name__ == "__main__":
    unittest.main()
