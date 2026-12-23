"""Tests of Scripts/ios/mac_only_screens.py: which types of the Mac's folders the iPhone app reaches, read from a small
made-up checkout, and how a link map's bytes are divided among them.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import contextlib
import gzip
import importlib.util
import io
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)

_spec = importlib.util.spec_from_file_location("mac_only_screens", AGENTS.parent / "ios" / "mac_only_screens.py")
screens = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(screens)

# The part of project.yml the tool reads: the iPhone target's list of what it leaves out, beside another target's.
PROJECT = '''targets:
  TextMouth:
    sources:
      - path: TextMouth
        excludes:
          - "Platform/iOS/**"
  TextMouthiOS:
    type: application
    sources:
      - path: TextMouth
        excludes:
          - "Platform/macOS/**"
          # A comment among the entries.
          - "Base/**"
      - path: Vendor/LICENSE
  Other:
    sources: []
'''
# A made-up app: what the phone uses, uses for a helper, and does not use, and what each platform alone compiles.
FILES = {
    "Platform/iOS/App/PhoneApp.swift": '''
        @main struct PhoneApp: App { var body: some Scene { WindowGroup { PhoneShelf() } } }
        ''',
    "Platform/iOS/Views/PhoneShelf.swift": '''
        // ReaderWindow is only named in a comment, and in a string: neither is a use.
        struct PhoneShelf: View {
            var body: some View {
                Text("ReaderWindow { \\(ShelfWindow.countText(3)) }").shelfStyle()
                SharedRow(mode: .plain)
            }
        }
        ''',
    "Platform/macOS/MacOnly.swift": "struct MacOnly { let window = ReaderWindow() }",
    "Base/InTheLibrary.swift": "struct InTheLibrary { let window = ReaderWindow() }",
    "Views/ShelfWindow.swift": '''
        struct ShelfWindow: View {
            @State private var sheet = ShelfSheet()
            var body: some View { ShelfToolbar() }
            static func countText(_ count: Int) -> String { plural(count) + Noun.books.rawValue }
            private static func plural(_ count: Int) -> String { "\\(count)" }
            static let unusedText = "never"
            enum Noun: String { case books }
        }
        private struct ShelfToolbar: View { var body: some View { EmptyView() } }
        ''',
    "Views/ShelfSheet.swift": "struct ShelfSheet: View { @StateObject var model = SheetModel() }",
    "Views/SharedRow.swift": '''
        struct SharedRow: View { enum Mode { case plain }; let mode: Mode; var body: some View { Text("row") } }
        #if os(macOS)
        extension SharedRow { var window: ReaderWindow { ReaderWindow() } }
        #endif
        extension View { func shelfStyle() -> some View { modifier(ShelfStyle()) } }
        struct ShelfStyle: ViewModifier {}
        ''',
    "Views/ReaderWindow.swift": "struct ReaderWindow: View { let sheet = ShelfSheet() }",
    "App/MenuCommands.swift": "struct BookCommands: Commands { let window = ReaderWindow() }",
    "ViewModels/SheetModel.swift": "final class SheetModel: ObservableObject {}",
}


class ScreensTestCase(unittest.TestCase):
    """A made-up checkout in a temporary folder."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.repo = Path(folder.name)
        (self.repo / "project.yml").write_text(PROJECT)
        for relative, text in FILES.items():
            path = self.repo / "TextMouth" / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)


class SourceTests(ScreensTestCase):
    """Which types the iPhone app reaches."""

    def groups(self):
        """(the types, those used, those used for helpers) of the made-up checkout."""
        types, loose, roots = screens.read_program(self.repo)
        return (types, *screens.reach(types, loose, roots))

    def test_the_mac_screens_fall_into_used_helpers_and_unused(self):
        types, used, helpers = self.groups()
        area = {name for name, entry in types.items() if entry.in_area}
        self.assertEqual(area & used, {"SharedRow", "ShelfStyle"}, "used by a phone screen, one through a View extension")
        self.assertEqual(area - used - set(helpers), {"ShelfToolbar", "ShelfSheet", "ReaderWindow", "BookCommands"})
        # The one helper the phone names, and the static members that one's code names; not the sheet of the window's body.
        self.assertEqual(helpers, {"ShelfWindow": {"countText", "plural", "Noun"}})
        self.assertNotIn("SheetModel", used, "a view model of an unused sheet alone")

    def test_what_the_iphone_target_does_not_compile_is_not_read(self):
        types, _, _ = self.groups()
        self.assertNotIn("MacOnly", types)
        self.assertNotIn("InTheLibrary", types)

    def test_a_helper_that_makes_a_value_of_its_type_uses_the_whole_type(self):
        for made in ("ShelfWindow()", "Self()"):
            path = self.repo / "TextMouth/Views/ShelfWindow.swift"
            path.write_text(FILES["Views/ShelfWindow.swift"].replace("{ plural(count) + Noun.books.rawValue }",
                                                                     "{ let window = " + made + "; return window.name }"))
            _, used, helpers = self.groups()
            self.assertIn("ShelfWindow", used, made)
            self.assertIn("ShelfSheet", used, "and so what the window's own code uses")
            self.assertEqual(helpers, {}, made)

    def test_naming_a_case_is_a_use_of_the_whole_type(self):
        members = dict((name, of_type) for name, of_type, _ in screens.members_of(
            "enum Sort { case title, author\n static let first = 1\n enum Way {}\n var label: String { \"\" } }"))
        self.assertEqual(members, {"title": False, "first": True, "Way": True, "label": False})

    def test_the_real_project_lists_its_excludes_where_the_tool_looks(self):
        found = screens.excluded_paths((screens.ROOT / "project.yml").read_text())
        self.assertIn("Platform/macOS/", found)
        self.assertIn("Parsers/", found)
        self.assertNotIn("Platform/iOS/", found, "that is the Mac target's")
        with self.assertRaises(ValueError):
            screens.excluded_paths("targets:\n  TextMouthiOS:\n    type: application\n")


class MaskTests(unittest.TestCase):
    """Comments and strings are blanked, position for position, and code in an interpolation is kept."""

    def test_names_in_comments_and_strings_are_blanked(self):
        for text, kept in (
            ('a // b\nc', "a\nc"), ("a /* b /* c */ d */ e", "a e"), ('x = "b" + c', "x = + c"),
            ('"a \\" b" c', "c"), ('"""\nb "quoted" {\n""" c', "\n\n c"), ('#"a " \\(b)"# c', "c"),
            ('"a \\(b + "c \\(d)") e" f', "b + d f"), ('#"a \\#(b) c"# d', "b d"), ('"a \\(f(x)) }" g', "f(x) g"),
            ('"never closed\nb', "\nb"),
        ):
            with self.subTest(text=text):
                masked = screens.masked(text)
                self.assertEqual(len(masked), len(text), "every character keeps its place")
                self.assertEqual([line.split() for line in masked.split("\n")], [line.split() for line in kept.split("\n")])

    def test_only_the_iphones_branches_are_kept(self):
        text = "#if os(macOS)\na\n#elseif DEBUG\nb\n#else\nc\n#endif\n#if os(iOS) && !DEBUG\nd\n#else\ne\n#endif\n#if FLAG\nf\n#else\ng\n#endif"
        self.assertEqual(screens.for_the_iphone(text).split(), ["c", "d", "f", "g"])
        for condition, value in (("os(macOS) || os(iOS)", True), ("FLAG || os(iOS)", True), ("FLAG && os(iOS)", None),
                                 ("FLAG && os(macOS)", False), ("!os(macOS)", True), ("!FLAG", None)):
            self.assertIs(screens.condition_value(condition), value, condition)


class MapTests(ScreensTestCase):
    """The bytes of a link map, by group."""

    # Demangled names in the forms swift-demangle prints, with the owner each has.
    OWNERS = (
        ("TextMouth.ShelfWindow.body.getter : some", ("ShelfWindow", "body")),
        ("static TextMouth.ShelfWindow.countText(Swift.Int) -> Swift.String", ("ShelfWindow", "countText")),
        ("closure #1 (TextMouth.Book) -> () in closure #2 () -> () in TextMouth.ShelfWindow.(row in _0A1B)() -> some",
         ("ShelfWindow", "row")),
        ("type metadata accessor for TextMouth.(ShelfToolbar in _0A1B)", ("ShelfToolbar", "")),
        ("protocol witness for SwiftUI.View.body.getter : A.Body in conformance TextMouth.ReaderWindow : SwiftUI.View in TextMouth",
         ("ReaderWindow", "")),
        ("generic specialization <TextMouth.Book> of TextMouth.ShelfWindow.open(A) -> ()", ("ShelfWindow", "open")),
        ("generic specialization <TextMouth.ReaderWindow> of Swift.Array.append(A) -> ()", ("ReaderWindow", "")),
        ("(extension in TextMouth):SwiftUI.View.shelfStyle() -> some", ("", "")),
        ("TextMouthBase.ShelfWindow.body.getter", ("", "")),
        ("_malloc", ("", "")),
    )

    def test_a_symbol_belongs_to_the_type_its_code_is_in(self):
        for name, owner in self.OWNERS:
            self.assertEqual(screens.owner_of(name), owner, name)

    def test_the_bytes_are_divided_among_the_groups(self):
        types, loose, roots = screens.read_program(self.repo)
        counted = screens.count([
            ("TextMouth.ShelfWindow.body.getter : some", 100), ("static TextMouth.ShelfWindow.countText(Swift.Int) -> ()", 10),
            ("type metadata accessor for TextMouth.(ShelfToolbar in _0A1B)", 20), ("TextMouth.ReaderWindow.init() -> ()", 7),
            ("TextMouth.SharedRow.body.getter : some", 40), ("TextMouth.SheetModel.deinit", 5),
            ("TextMouth.PhoneShelf.body.getter : some", 60), ("_malloc", 1000),
        ], types, *screens.reach(types, loose, roots))
        self.assertEqual(counted.unused, {"ShelfToolbar": 20, "ReaderWindow": 7})
        self.assertEqual(counted.helpers, {"ShelfWindow": 100})
        self.assertEqual((counted.kept, counted.area, counted.elsewhere, counted.types), (10, 177, {"SheetModel": 5}, 242))

    def test_a_map_is_read_plain_or_compressed_and_its_zero_fill_left_out(self):
        text = ("# Path: /x/TextMouth\n# Object files:\n[  0] /x/App.o\n# Sections:\n"
                "0x1000\t0x100\t__TEXT\t__text\n0x2000\t0x100\t__DATA\t__bss\n# Symbols:\n"
                "0x1000\t0x10\t[  0] _$s9TextMouth12ReaderWindowV\n0x1000\t0x10\t[  0] _alias\n0x2000\t0x40\t[  0] _zeros\n")
        plain, compressed = self.repo / "map.txt", self.repo / "map.txt.gz"
        plain.write_text(text)
        compressed.write_bytes(gzip.compress(text.encode()))
        with mock.patch.object(screens, "demangle", lambda names: [name.replace("_$s9TextMouth12ReaderWindowV", "TextMouth.ReaderWindow")
                                                                   for name in names]):
            for path in (plain, compressed):
                self.assertEqual(screens.symbols_in(path), [("TextMouth.ReaderWindow", 16)])
            lines = screens.lines_for(self.repo, plain)
        self.assertIn("Can go as it is: 16 bytes, of types nothing on the iPhone names.", lines)
        self.assertIn("  The largest, unused: ReaderWindow 16.", lines)

    def test_a_demangler_that_loses_a_line_is_refused(self):
        with mock.patch.object(screens.subprocess, "run", return_value=mock.Mock(stdout="one\n")):
            with self.assertRaises(ValueError):
                screens.demangle(["one", "two"])


class CommandLineTests(ScreensTestCase):
    """The command line takes a map or --sources-only, never both or neither."""

    def test_the_groups_alone_need_no_map(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(screens.main(["--sources-only", "--repo", str(self.repo)]), 0)
        self.assertIn("declare 7 types", out.getvalue())
        self.assertIn("helpers of ShelfWindow: Noun, countText, plural", out.getvalue())

    def test_neither_or_both_is_a_usage_error(self):
        for argv in ([], ["map.txt", "--sources-only"]):
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as stopped:
                screens.main(argv)
            self.assertEqual(stopped.exception.code, 2, argv)


if __name__ == "__main__":
    unittest.main()
