import XCTest

/// Feeds: the sheets that add them, their rows in the Library, and what opens from a feed and an episode. The feed comes from a
/// web site that `runner_mac_ui.py` serves on the same computer.
final class FeedScreens: ScreenWalk {
    /// The feed's title and its newest episode's, as the site's feed.xml says them.
    private static let feed = "The Harbor Bulletin"
    private static let episode = "Ropes and ladders"

    override func walk() throws {
        try read("Add Feed", showing: "Feed or web page address") { key("f", [.command, .shift]) }
        try read("Add Feed with a choice", showing: "Feeds on this page") { try subscribe(to: "feeds.html") }
        try read("Feed over plain http", showing: "This Feed Uses Plain http") { try subscribe(to: "feed.xml") }
        try readFrontWindow("Library with a feed")
        try readFrontWindow("Feed") { try openFeed() }
        try read("Feed Settings", showing: "This Feed's Settings") {
            try openFeed()
            try menu("Library", "Folder or Feed Settings")
        }
        try read("Episode description", showing: "Description of \(Self.episode)") {
            try openFeed()
            try contextMenu(of: Self.episode, "Show Description…")
        }
        // Unsubscribe asks only when it would delete what TextMouth kept of a removed download, and unsubscribes at once otherwise.
        try read("Delete Feed", showing: "Delete the feed", partly: true, closing: .escape(2)) {
            try openFeed()
            try menu("Library", "Folder or Feed Settings")
            try press("Delete Feed…")
        }
        try once("a download") {
            try openFeed()
            // Subscribing may have fetched the newest episode already, and its menu then has no Download.
            try found(row(Self.episode), "row of \(Self.episode)").rightClick()
            let download = app.windows.menuItems["Download"].firstMatch
            if download.waitForExistence(timeout: 3) { download.click() } else { key(.escape) }
            pause(10)
        }
        try readFrontWindow("Feed with a download") { try openFeed() }
        try read("Move to Library", showing: "Destination folder") {
            try openFeed()
            try openRow(Self.episode)
            try found(reader(of: app), "reader of the episode", within: Self.patience)
            try menu("Book", "Move to Library…")
        }
        try read("Import Subscriptions", showing: "Folder to hold the imported feeds' folders") {
            try closeReader()
            try menu("Library", "Import OPML…")
            choose(Self.sample("feeds/opml-subscriptions.opml").path)
        }
    }

    /// Gives Add Feed the address of a page of the site.
    private func subscribe(to name: String) throws {
        key("f", [.command, .shift])
        try enter(try page(name), into: "Feed or web page address")
        key(.return)
    }

    /// Shows the feed's episodes in the Library.
    private func openFeed() throws {
        if row(Self.episode).exists { return }
        key("1", .command)
        pause(1)
        try openRow(Self.feed)
        try found(row(Self.episode), "row of \(Self.episode)")
    }
}
