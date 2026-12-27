"""Tests of the Mac's committed TextMouth scheme, its host-free test bundle, and the Mac's one architecture in the
generated project (TL43, TL44).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Every Mac build and test names the scheme TextMouth. project.yml's `schemes:` block writes it, so that it runs the
host-free bundle, TextMouthModuleTests, after the hosted one; without the block xcodebuild makes a scheme of its own
that tests only the bundles the app hosts, and the host-free bundle's classes would never run. These tests read the
committed project, so a regeneration that lost the block, reordered the bundles, or gave the host-free bundle a test
host fails here, before the run on GitHub.

xcodebuild's own scheme also built only the run destination's architecture, arm64, where the committed scheme builds
the targets' own; so the project names the Mac's architecture itself, and a regeneration that lost it, which would
make every Release build universal and double the Mac app, fails here too.
"""
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "Scripts" / "test"))
import testkit  # noqa: E402  (imported by path, after sys.path is set)

SCHEME = ROOT / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / "TextMouth.xcscheme"
PROJECT = ROOT / "TextMouth.xcodeproj" / "project.pbxproj"
# The host-free bundle's identifier, which marks its build configurations in the project.
MODULE_BUNDLE_IDENTIFIER = "com.textmouth.TextMouthModuleTests"
# The one architecture every Mac target builds for, and the project-wide setting that names it (project.yml's
# `settings: base:`, which XcodeGen writes into the project's own configurations, quoting the key for its brackets).
MAC_ARCHITECTURE = "arm64"
MAC_ARCHITECTURE_SETTING = '"ARCHS[sdk=macosx*]"'


def section(text, tag):
    """The text of the scheme's first <tag ...> ... </tag> element, or "" when it has none."""
    start = text.find(f"<{tag}")
    end = text.find(f"</{tag}>", start)
    return text[start:end] if start >= 0 and end >= 0 else ""


def testables(scheme):
    """The scheme's test bundles in its order, as (bundle name, its TestableReference's text)."""
    references = re.findall(r"<TestableReference(.*?)</TestableReference>", section(scheme, "TestAction"), re.S)
    return [(re.search(r'BlueprintName = "(\w+)"', reference).group(1), reference) for reference in references]


def module_bundle_settings(project):
    """The buildSettings text of each of the host-free bundle's build configurations in the project."""
    blocks = re.findall(r"buildSettings = \{(.*?)\n\t\t\t\};", project, re.S)
    return [block for block in blocks if f"PRODUCT_BUNDLE_IDENTIFIER = {MODULE_BUNDLE_IDENTIFIER};" in block]


def project_level_settings(project):
    """The buildSettings text of the project's own build configurations, which every target inherits: those that the
    PBXProject object's buildConfigurationList names, in its order (Debug, then Release)."""
    list_id = re.search(r"isa = PBXProject;.*?buildConfigurationList = (\w+)", project, re.S).group(1)
    # The configuration list names its configurations as `<id> /* <name> */,` lines.
    listed = re.search(rf"\t\t{list_id} /\*[^*]*\*/ = \{{.*?buildConfigurations = \((.*?)\);", project, re.S).group(1)
    settings = []
    for configuration_id in re.findall(r"(\w+) /\*", listed):
        block = re.search(rf"\t\t{configuration_id} /\*[^*]*\*/ = \{{\s*isa = XCBuildConfiguration;\s*"
                          r"buildSettings = \{(.*?)\n\t\t\t\};", project, re.S)
        settings.append(block.group(1))
    return settings


def mac_architecture_values(project):
    """Every value the project gives the Mac's architectures, from any configuration of the project or a target: an
    unconditional ARCHS, which a Mac target would take, and an ARCHS for the Mac's SDK alone. Values are unquoted."""
    pattern = rf'^\t+(?:ARCHS|{re.escape(MAC_ARCHITECTURE_SETTING)}) = (.*?);$'
    return [value.strip('"') for value in re.findall(pattern, project, re.M)]


class TheMacSchemeTests(unittest.TestCase):
    """The committed scheme runs both Mac bundles, the hosted one first, as xcodebuild's own scheme ran the one."""

    def setUp(self):
        self.assertTrue(SCHEME.exists(), "the TextMouth scheme is not committed: has project.yml lost its schemes: block?")
        self.scheme = SCHEME.read_text(encoding="utf-8")

    def test_the_scheme_tests_the_bundles_of_testkits_folders_in_their_order(self):
        # testkit finds a class's bundle by its folder, so the scheme's bundles are those folders' targets, and the
        # hosted bundle, the suite's long run, comes first.
        self.assertEqual([name for name, _ in testables(self.scheme)], list(testkit.MAC_TEST_FOLDERS))
        self.assertEqual(testkit.MAC_TEST_FOLDERS[0], testkit.TEST_TARGET)

    def test_no_bundle_is_skipped_or_run_in_parallel(self):
        for name, reference in testables(self.scheme):
            self.assertIn('skipped = "NO"', reference, name)
            self.assertIn('parallelizable = "NO"', reference, name)

    def test_the_tests_build_debug_without_coverage_and_with_the_run_actions_environment(self):
        test_action = section(self.scheme, "TestAction")
        self.assertIn('buildConfiguration = "Debug"', test_action)
        self.assertIn('shouldUseLaunchSchemeArgsEnv = "YES"', test_action)
        self.assertNotIn("codeCoverageEnabled", test_action)
        self.assertNotIn("<EnvironmentVariables>", self.scheme)

    def test_the_scheme_builds_the_app_for_every_action(self):
        entry = section(self.scheme, "BuildActionEntries")
        self.assertIn('BlueprintName = "TextMouth"', entry)
        for action in ("Testing", "Running", "Profiling", "Archiving", "Analyzing"):
            self.assertIn(f'buildFor{action} = "YES"', entry, action)

    def test_both_schemes_pin_english_and_the_united_states_for_tests_only(self):
        # Tests stay in en_US regardless of the test Mac's locale (TL14), while LaunchAction stays unpinned.
        for name in ("TextMouth", "TextMouthiOS"):
            scheme = (ROOT / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / f"{name}.xcscheme").read_text(encoding="utf-8")
            test_action = section(scheme, "TestAction")
            launch_action = section(scheme, "LaunchAction")
            self.assertIn('language = "en"', test_action, name)
            self.assertIn('region = "US"', test_action, name)
            self.assertNotIn("language =", launch_action, name)
            self.assertNotIn("region =", launch_action, name)


class TheHostFreeBundleTests(unittest.TestCase):
    """The host-free bundle has no test host in either configuration, and its folder holds its classes."""

    def test_both_configurations_set_no_test_host_and_no_bundle_loader(self):
        configurations = module_bundle_settings(PROJECT.read_text(encoding="utf-8"))
        self.assertEqual(len(configurations), 2, "the host-free bundle should have a Debug and a Release configuration")
        for settings in configurations:
            self.assertIn('TEST_HOST = "";', settings)
            self.assertIn('BUNDLE_LOADER = "";', settings)

    def test_the_bundles_folder_holds_its_own_check(self):
        classes = testkit.mac_test_classes(ROOT)
        self.assertEqual(classes["HostFreeBundleTests"].bundle, testkit.MODULE_TESTS_FOLDER)


class TheMacArchitectureTests(unittest.TestCase):
    """Every Mac target builds for arm64 alone, whatever the scheme: the Mac app holds one copy of its code."""

    def setUp(self):
        self.project = PROJECT.read_text(encoding="utf-8")

    def test_both_of_the_projects_own_configurations_name_arm64_for_the_mac(self):
        configurations = project_level_settings(self.project)
        self.assertEqual(len(configurations), 2, "the project should have a Debug and a Release configuration")
        for settings in configurations:
            self.assertIn(f"{MAC_ARCHITECTURE_SETTING} = {MAC_ARCHITECTURE};", settings)

    def test_no_configuration_gives_the_mac_another_architecture(self):
        # A target's own ARCHS overrides the project's, so a target that named "$(ARCHS_STANDARD)" or x86_64 would
        # build universal again; the FFmpeg targets' own ARCHS, arm64, is the one other value there is.
        values = mac_architecture_values(self.project)
        self.assertGreaterEqual(len(values), 2, "the project's own two configurations should be among them")
        self.assertEqual(set(values), {MAC_ARCHITECTURE})


if __name__ == "__main__":
    unittest.main()
