"""Tests for Scripts/test/screen_walks.py, the rule that every screen has an interface test that reads it whole (B502)."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "Scripts/test"))
import screen_walks as walks

SHELF = "Views/Shelf.swift"
APP = {
    SHELF: """struct Shelf: View {
    enum Panel: Identifiable {
        case details, notes(Book)
        /// A case's own comment.
        case cover // and one behind it
    }
    var body: some View {
        // Once this was .sheet(item: $old) { _ in }
        List {}.sheet(item: $panel, onDismiss: closed) { panel in }
            .popover(
                isPresented: $asksForName
            ) {}
    }
}
""",
    "Platform/iOS/App/Pages.swift": "NavigationLink { Help() }\nNavigationLink(title) { Keys() }\n",
    "Platform/macOS/Windows.swift": """    Settings {
    }
let window = NSWindow(contentView: view)
func show(_ window: NSWindow) {}
""",
}
TESTS = {
    walks.MAC: {
        walks.FIRST_WALK: 'read("Details", showing: "Title")\nread("Cover", showing: "Cover")\nread("Notes", showing: "Notes")',
        "SettingsTests.swift": 'final class SettingsTests: XCTestCase {\n    func testEveryTab() {}\n    let words = "Name"\n}',
    },
    walks.PHONE: {"PhoneScreens.swift": 'try read("Help", showing: "Help")'},
}
TABLE = f"""# A comment.

{SHELF} | $panel, Panel.details | Details
{SHELF} | $panel, Panel.notes | Notes
{SHELF} | $panel, Panel.cover | Details; Cover
{SHELF} | $asksForName | - the system's own panel
Platform/iOS/App/Pages.swift | NavigationLink | Help
Platform/iOS/App/Pages.swift | NavigationLink #2 | Help
Platform/macOS/Windows.swift | Settings | SettingsTests.testEveryTab
Platform/macOS/Windows.swift | NSWindow | Cover
"""


class ScreenWalksTests(unittest.TestCase):
    def found(self, old="", new="", app=APP, tests=TESTS):
        """The findings with `old` in the table replaced by `new`."""
        self.assertIn(old, TABLE)
        return list(walks.findings(app, tests, TABLE.replace(old, new) if old else TABLE))

    def test_a_table_that_names_every_screen_has_no_findings(self):
        self.assertEqual(self.found(), [])

    def test_a_screen_without_a_row_is_named_with_what_to_do(self):
        for row, place, presenter in [
            (f"{SHELF} | $asksForName | - the system's own panel\n", f"{SHELF}:10", "$asksForName"),
            ("Platform/iOS/App/Pages.swift | NavigationLink #2 | Help\n", "Platform/iOS/App/Pages.swift:2", "NavigationLink #2"),
            ("Platform/macOS/Windows.swift | NSWindow | Cover\n", "Platform/macOS/Windows.swift:3", "NSWindow"),
        ]:
            with self.subTest(presenter):
                [finding] = self.found(row)
                self.assertIn(f"TextMouth/{place}: screen-walks: no interface test reads what {presenter} presents.", finding)
                self.assertIn(f'add the row "{place.rpartition(":")[0]} | {presenter} | NAME" to {walks.TABLE_NAME}', finding)

    def test_a_new_case_of_a_sheets_enumeration_needs_a_row_too(self):
        [finding] = self.found(f"{SHELF} | $panel, Panel.notes | Notes\n")
        self.assertTrue(finding.startswith(f"TextMouth/{SHELF}:2: screen-walks: no interface test reads the sheet notes."))
        self.assertIn(f'"{SHELF} | $panel, Panel.notes | NAME"', finding)

    def test_a_row_for_what_is_gone_is_named(self):
        [finding] = self.found("$asksForName |", "$asksForName | - the system's own panel\nViews/Shelf.swift | $old |")
        self.assertIn(f"{walks.TABLE_NAME}:7: screen-walks: {SHELF} no longer presents $old", finding)
        [finding] = self.found("Panel.notes | Notes\n", f"Panel.notes | Notes\n{SHELF} | $panel, Panel.spine | Notes\n")
        self.assertIn(f"{walks.TABLE_NAME}:5: screen-walks: Panel has no case spine", finding)

    def test_a_name_needs_a_walk_or_a_test(self):
        # "Name" is a word of a test that is no walk. The Mac's walk has Cover, which doesn't read the iPhone's page.
        for old, new in [
            ("Details; Cover", "Details; Name"), ("testEveryTab", "testEveryPage"),
            ("NavigationLink #2 | Help", "NavigationLink #2 | Cover"),
        ]:
            with self.subTest(new):
                [finding] = self.found(old, new)
                self.assertRegex(finding, rf"{walks.TABLE_NAME}:\d+: screen-walks: no walk reads a screen ")

    def test_an_exception_says_why(self):
        [finding] = self.found("- the system's own panel", "- later")
        self.assertIn("say why no interface test can open what $asksForName presents", finding)

    def test_a_row_of_another_shape_is_named(self):
        with self.assertRaisesRegex(ValueError, rf"{walks.TABLE_NAME}:6: a row is FILE"):
            self.found("$asksForName |", "$asksForName")

    def test_a_commit_from_before_the_walks_is_not_held_to_them(self):
        with self.assertRaises(KeyError):
            self.found(tests={walks.MAC: {}, walks.PHONE: {}})


if __name__ == "__main__":
    unittest.main()
