"""Tests of project_sources.py: the one reader of a target's sources in project.yml (TL61).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Each test reads a small project.yml written here, and lists folders from a throwaway tree, except the one that reads the
repository's own project.yml.
"""
import re
import tempfile
import unittest
from pathlib import Path

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import project_sources as ps  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]


def project(sources, target="Bundle", after="    settings:\n      base:\n        X: y\n"):
    """A project.yml whose target `target` has the `sources` lines (each given without its six spaces of indent), between
    another target before it and one after it."""
    listed = "".join(f"      {line}\n" if line else "\n" for line in sources)
    return ("name: Demo\noptions:\n  bundleIdPrefix: com.example\ntargets:\n"
            "  Before:\n    sources:\n      - Before/Early.swift\n"
            f"  {target}:\n    type: bundle.unit-test\n    sources:\n{listed}{after}"
            "  After:\n    sources:\n      - After/Late.swift\n")


class ReadingTests(unittest.TestCase):
    """Every form of a source this reader reads, and what each compiles."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name in ("Bundle/Own.swift", "Bundle/Deeper/Nested.swift", "Shared/One.swift", "Shared/Two.swift",
                     "Shared/Notes.txt", "Helpers/Three.swift", "Helpers/More/Four.swift", "Fixtures/Pack/Not.swift",
                     "Odd.Folder/Five.swift", "Resources/Data.json"):
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("// x\n")

    def compiled(self, text, target="Bundle"):
        """The Swift files the target compiles, as the tree in `self.root` holds them."""
        return ps.compiled_swift_files(ps.target_sources(text, target), ps.files_on_disk(self.root))

    def test_a_file_a_folder_and_a_path_entry_are_each_read(self):
        """TL61: `- X.swift`, a listed folder, and `- path:` (a file or a group) all compile, a folder reference does not."""
        text = project(["- Bundle", "- Shared/One.swift", "- path: Shared/Two.swift", "- path: Helpers",
                        "- path: Fixtures/Pack", "  type: folder", "  buildPhase: resources", "- Resources/Data.json"])
        self.assertEqual(self.compiled(text), ["Bundle/Deeper/Nested.swift", "Bundle/Own.swift", "Shared/One.swift",
                                               "Shared/Two.swift", "Helpers/More/Four.swift", "Helpers/Three.swift"])
        sources = ps.target_sources(text, "Bundle")
        self.assertEqual([(source.path, source.type, source.build_phase) for source in sources][4],
                         ("Fixtures/Pack", "folder", "resources"))
        self.assertEqual(sources[0].line, 11, "each source knows its line in project.yml")

    def test_comments_quotes_and_spacing_are_read_as_yaml_reads_them(self):
        """A comment after a path, a comment line between entries, a quoted path, `./` and a trailing slash, and the
        options in another column."""
        text = project(["- Shared/One.swift  # a note about the file", "# a comment between the entries",
                        "- \"Shared/Two.swift\"", "- './Helpers/'", "-   path: Odd.Folder", "    type: group",
                        "    compilerFlags:", "      - -DX", "- path: Bundle/Own.swift # a note", "  name: Renamed"])
        self.assertEqual([source.path for source in ps.target_sources(text, "Bundle")],
                         ["Shared/One.swift", "Shared/Two.swift", "Helpers", "Odd.Folder", "Bundle/Own.swift"])
        self.assertEqual(self.compiled(text), ["Shared/One.swift", "Shared/Two.swift", "Helpers/More/Four.swift",
                                               "Helpers/Three.swift", "Odd.Folder/Five.swift", "Bundle/Own.swift"])

    def test_what_compiles_follows_the_type_and_the_build_phase(self):
        """A build phase other than `sources`, or a folder reference, compiles nothing; a path with an extension is a file
        unless it is made a group; `buildPhase: sources` and `type: file` change nothing for a Swift file."""
        for lines, expected in (
            (["- path: Shared/One.swift", "  buildPhase: resources"], []),
            (["- path: Shared/One.swift", "  buildPhase: none"], []),
            (["- path: Helpers", "  buildPhase: headers"], []),
            (["- path: Helpers", "  type: folder"], []),
            (["- path: Shared/One.swift", "  buildPhase: sources", "  type: file"], ["Shared/One.swift"]),
            (["- Odd.Folder"], []),
            (["- path: Odd.Folder", "  type: group"], ["Odd.Folder/Five.swift"]),
            (["- path: Helpers", "  type: file"], []),
            (["- Shared/Notes.txt", "- Missing/Gone.swift", "- MissingFolder"], ["Missing/Gone.swift"]),
        ):
            self.assertEqual(self.compiled(project(lines)), expected, lines)

    def test_one_source_on_the_keys_line_and_a_list_at_the_keys_indent_are_read(self):
        """`sources: Folder` is one source; a list may stand at its key's own indent, as YAML allows."""
        single = "targets:\n  Bundle:\n    sources: Shared\n    settings: {}\n"
        self.assertEqual(self.compiled(single), ["Shared/One.swift", "Shared/Two.swift"])
        level = "targets:\n  Bundle:\n    sources:\n    - Shared/One.swift\n    - path: Helpers\n      type: group\n    dependencies:\n    - target: App\n"
        self.assertEqual(self.compiled(level), ["Shared/One.swift", "Helpers/More/Four.swift", "Helpers/Three.swift"])

    def test_the_list_ends_with_its_target_whatever_follows_it(self):
        """The old reading ran on to the next `settings:`, the next target's sources with it; the list ends at its target's
        end, and a target with no sources has none."""
        last = project(["- Shared/One.swift"], after="")
        self.assertEqual(self.compiled(last), ["Shared/One.swift"])
        self.assertEqual(ps.target_sources("targets:\n  Bundle:\n    type: tool\n  After:\n    sources:\n      - X\n", "Bundle"),
                         [])
        self.assertIsNone(ps.target_sources(project(["- Shared"]), "Missing"))
        self.assertIsNone(ps.target_sources("name: Demo\n", "Bundle"))
        self.assertIsNone(ps.target_sources("", "Bundle"))

    def test_a_harmless_option_is_passed_over_whatever_it_holds(self):
        """Options that leave which files compile as they are: a name, a group, flags as a list, a missing-path switch."""
        text = project(["- path: Helpers", "  name: Help", "  group: Support/Help", "  compilerFlags:", "    - -Onone",
                        "    - -DTEST", "  createIntermediateGroups: true", "  optional: true", "  attributes: [Weak]",
                        "  resourceTags: [tag]", "  headerVisibility: project"])
        self.assertEqual(self.compiled(text), ["Helpers/More/Four.swift", "Helpers/Three.swift"])


class RefusingTests(unittest.TestCase):
    """What the reader cannot read faithfully is refused, naming its line, never passed over (TL61)."""

    def refused(self, text, target="Bundle"):
        """The message of the SourcesError reading `target` in `text` raises."""
        with self.assertRaises(ps.SourcesError) as raised:
            ps.target_sources(text, target)
        return str(raised.exception)

    def test_an_option_that_changes_which_files_compile_is_refused(self):
        for option in ("excludes:\n        - \"**/Mac/*\"", "includes: [\"*.swift\"]", "destinationFilters: [iOS]",
                       "inferDestinationFiltersByPath: true", "explicitFolders: [Data]", "unknownKey: x"):
            message = self.refused(project(["- path: Helpers", f"  {option}"]))
            self.assertIn("line 12:", message, option)
            self.assertIn("cannot read", message, option)

    def test_a_type_or_build_phase_it_does_not_know_is_refused(self):
        self.assertIn("syncedFolder", self.refused(project(["- path: Helpers", "  type: syncedFolder"])))
        self.assertIn("line 12:", self.refused(project(["- path: Helpers", "  buildPhase:", "    copyFiles:",
                                                         "      destination: resources"])))
        self.assertIn("copyFiles", self.refused(project(["- path: Helpers", "  buildPhase: copyFiles"])))

    def test_a_form_that_is_not_a_plain_list_of_paths_and_objects_is_refused(self):
        for lines in (["- {path: Helpers, type: folder}"], ["- [Helpers]"], ["- &shared Helpers"], ["- *shared"],
                      ["- !path Helpers"], ["- \"Help\\\\ers\""], ["-"], ["- name: Help"], ["- path:"],
                      ["- path: /Users/reader/Helpers"], ["- ../Outside"], ["- path: Helpers", "  path: Shared"],
                      ["- Helpers", "  type: folder"]):
            message = self.refused(project(lines))
            self.assertRegex(message, r"^line \d+: ", lines)
        self.assertIn("flow list", self.refused("targets:\n  Bundle:\n    sources: [A, B]\n"))

    def test_a_target_that_may_take_sources_from_elsewhere_is_refused(self):
        self.assertIn("templates", self.refused("targets:\n  Bundle:\n    templates:\n      - Kit\n    sources:\n      - A\n"))
        self.assertIn("<<", self.refused("targets:\n  Bundle:\n    <<: *base\n    sources:\n      - A\n"))
        self.assertIn("not its keys", self.refused("targets:\n  Bundle: *base\n"))

    def test_a_tab_before_a_line_is_refused(self):
        self.assertIn("tab", self.refused("targets:\n  Bundle:\n    sources:\n\t- A\n"))

    def test_what_could_bring_in_sources_the_reader_cannot_see_is_refused(self):
        """fu49bcheck: XcodeGen merges a spec named by a top-level `include` into this one and expands `${NAME}` in a path
        or a key, and YAML lets a key be quoted or merged in with `<<`, so each could add or hide a source: each is
        refused, naming its line, never read as no sources."""
        for text, line in (
            ("include:\n  - more.yml\n" + project(["- Bundle"]), 1),
            ("include: more.yml\n" + project(["- Bundle"]), 1),
            (project(["- path: ${SHARED}/One.swift"]), 11),
            (project(["- ${SHARED}"]), 11),
            (project(["- Bundle"]).replace("  After:\n", "  ${AFTER}:\n"), 15),
            ("targets:\n  \"Bundle\":\n    sources:\n      - A\n", 2),
            ("targets:\n  Bundle:\n    \"sources\":\n      - Hidden.swift\n", 3),
            ("<<: *base\ntargets:\n  Bundle:\n    sources:\n      - A\n", 1),
            ("targets:\n  <<: *more\n  Bundle:\n    sources:\n      - A\n", 2),
            ("targets: *all\n", 1),
        ):
            self.assertRegex(self.refused(text), rf"^line {line}: ", text)
        # A list at its key's own indent is still read, as YAML reads it.
        self.assertEqual([source.path for source in ps.target_sources(
            "targets:\n  Bundle:\n    sources:\n    - A\n    dependencies:\n    - target: App\n", "Bundle")], ["A"])


class TheRepositorysProjectTests(unittest.TestCase):
    """The repository's own project.yml, as every tool reads it."""

    def test_every_test_target_is_read_and_its_listed_files_are_its_plain_entries(self):
        """Each test target reads without a refusal; what it compiles from outside its own folder is what its `- X.swift`
        lines list, while the project uses no other form for Swift files (a new form shows here)."""
        text = (ROOT / "project.yml").read_text(encoding="utf-8")
        for target in ("TextMouthProductionTests", "TextMouthModuleTests", "TextMouthiOSTests", "TextMouthiOSUITests"):
            sources = ps.target_sources(text, target)
            self.assertTrue(sources, target)
            self.assertEqual(sources[0].path, target, f"{target} lists its own folder first")
            compiled = ps.compiled_swift_files(sources, ps.files_on_disk(ROOT))
            outside = [path for path in compiled if not path.startswith(f"{target}/")]
            plain = [source.path for source in sources if source.path.endswith(".swift") and not source.type
                     and not source.build_phase]
            self.assertEqual(outside, plain, target)
            self.assertTrue(all(re.fullmatch(r"[\w./+-]+\.swift", path) for path in outside), target)


if __name__ == "__main__":
    unittest.main()
