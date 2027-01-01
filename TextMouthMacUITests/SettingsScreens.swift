import XCTest

/// The sheets that open from Settings. `FormattedTextTreeMacUITests` reads its tabs.
final class SettingsScreens: ScreenWalk {
    override func walk() throws {
        // Two copies of one book, for the duplicates.
        let name = "format-samples/docx/page-breaks.docx"
        add(name)
        once("a second copy") {
            app.open(Self.sample(name))
            press("Keep Both")
            pause(3)
            if reader(of: app).exists { key("w", .command) }
        }

        try read("Add Substitution Rule", showing: "Search pattern") { show("Text", press: "Add a new substitution rule") }
        try read("Edit Substitution Rule", showing: "Search pattern") {
            show("Text")
            // The list's first rule.
            contextMenu(of: app.windows.tables.cells.firstMatch, "Edit Rule")
        }
        try read("New View", showing: "Sort By") { show("Library", press: "New View…") }
        try read("New View with a condition", showing: "Remove condition 1") {
            show("Library", press: "New View…")
            press("Add Condition")
        }
        try read("Filter Presets", showing: "Add Preset") { show("Storage", press: "Filter Presets…") }
        try read("New Filter Preset", showing: "New Filter Preset", closing: .escape(2)) {
            show("Storage", press: "Filter Presets…")
            press("Add Preset")
        }
        try read("Find Duplicate Books", showing: "duplicate group", partly: true) {
            show("Storage", press: "Find duplicate books")
            press("Scan for Duplicates")
        }
        try read("Compare Libraries", showing: "Compare Libraries, results", closing: .button("Done")) {
            show("Storage", press: "Compare Libraries…")
            choose(Self.sample("stored-v0.4.11").path)
        }
        once("a question after each import") {
            show("Storage", press: "Original file handling")
            app.menuItems["Ask Each Time"].firstMatch.click()
        }
        try read("Original file", showing: "Keep") { app.open(Self.sample("format-samples/eml/cafe-hours.eml")) }
    }

    /// Opens Settings at a tab, and presses a button there.
    private func show(_ tab: String, press button: String? = nil) {
        key(",", .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssertTrue(settings.waitForExistence(timeout: Self.patience), "No Settings")
        settings.toolbars.buttons[tab].firstMatch.click()
        pause(1)
        if let button { press(button) }
    }
}
