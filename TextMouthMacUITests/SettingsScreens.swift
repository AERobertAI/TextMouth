import XCTest

/// The sheets that open from Settings. `FormattedTextTreeMacUITests` reads its tabs.
final class SettingsScreens: ScreenWalk {
    override func walk() throws {
        // Two copies of one book, for the duplicates.
        let name = "format-samples/docx/page-breaks.docx"
        try add(name)
        try once("a second copy") {
            app.open(Self.sample(name))
            try press("Keep Both")
            pause(3)
            if reader(of: app).exists { key("w", .command) }
        }

        try read("Add Substitution Rule", showing: "Search pattern") { try show("Text", press: "Add a new substitution rule") }
        try read("Edit Substitution Rule", showing: "Search pattern") {
            try show("Text")
            // The list's first rule.
            try found(settings.buttons["Edit"].firstMatch, "rule to edit").click()
        }
        try read("New View", showing: "Sort By") { try show("Library", press: "New View…") }
        // Add Condition lies at the sheet's lower edge, where a click added none on January 1, 2027.
        try read("New View, with a condition", showing: "Remove condition 1") {
            try show("Library", press: "New View…")
            try press("Add Condition")
        }
        try read("Edit View, with a condition", showing: "Remove condition 1") {
            try show("Library")
            // A built-in view that has one.
            try press("Unopened, built in", partly: true)
            try press("Edit…")
        }
        try read("Filter Presets", showing: "Add Preset") { try show("Storage", press: "Filter Presets…") }
        try read("New Filter Preset", showing: "New Filter Preset", closing: .escape(2)) {
            try show("Storage", press: "Filter Presets…")
            try press("Add Preset")
        }
        try read("Find Duplicate Books", showing: "duplicate group", partly: true) {
            try show("Storage", press: "Find duplicate books")
            try press("Scan for Duplicates")
        }
        try read("Compare Libraries", showing: "Compare Libraries, results", closing: .button("Done")) {
            try show("Storage", press: "Compare Libraries")
            choose(Self.sample("stored-v0.4.11").path)
        }
        try once("a question after each import") {
            try show("Storage", press: "Original file handling")
            try found(app.menuItems["Ask Each Time"].firstMatch, "Ask Each Time").click()
        }
        try read("Original file", showing: "Keep") { app.open(Self.sample("format-samples/eml/cafe-hours.eml")) }
    }

    /// The window of Settings.
    private var settings: XCUIElement { app.windows["com_apple_SwiftUI_Settings_window"] }

    /// Opens Settings at a tab, and presses a button there.
    private func show(_ tab: String, press button: String? = nil) throws {
        key(",", .command)
        try found(settings.toolbars.buttons[tab].firstMatch, "tab \(tab) of Settings").click()
        pause(1)
        if let button { try press(button) }
    }
}
