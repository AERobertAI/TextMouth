import XCTest

/// The iPhone's Library with a folder, the sheets about folders, and the books removed lately.
final class PhoneLibraryScreens: PhoneScreenWalk {
    private static let folder = "Harbor Shelf"

    override func launchTheGroup() throws -> XCUIApplication {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        _ = try makeFolder(named: Self.folder, in: app)
        return app
    }

    override func walk() throws {
        let row = "\(Self.folder), 0 books"
        try read("Library with a folder", showing: row, partly: false, showsAlready: true, opening: {}, closing: nil)
        try read("Rename Folder", showing: "Rename Folder", leavingBy: "Cancel") { try choose("Rename Folder...", of: Self.folder) }
        try read("Move Folder", showing: "Move Folder: \(Self.folder)", leavingBy: "Cancel") {
            try choose("Move Folder...", of: Self.folder)
        }
        try read("Move to Folder", showing: "New Folder...", leavingBy: "Cancel") {
            try choose("Move to Folder...", of: Self.bookTitle)
        }
        try read("Add from URL", showing: "Add from URL", leavingBy: "Cancel") {
            try tap("Add to Library")
            try tap("Add from URL…")
        }
        try read("Recently Deleted", showing: "More", leavingBy: "Close") {
            try choose("Remove from Library...", of: Self.bookTitle)
            try found(app.alerts.buttons["Remove"].firstMatch, "question before the book is removed").tap()
            openSettings(in: app)
            try pressInSettings("Recently Deleted", until: app.navigationBars["Recently Deleted"], in: app)
        }
    }
}

/// A folder that holds a book, and the sheet that asks what becomes of the book when the folder goes.
final class PhoneFolderScreens: PhoneScreenWalk {
    private static let folder = "Harbor Shelf"

    override func launchTheGroup() throws -> XCUIApplication {
        let app = try launchIntoTheReader()
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let book = button(beginning: Self.bookTitle, in: app)
        XCTAssertTrue(book.appears(within: Self.patience), "No row of the book")
        book.press(forDuration: 1.5)
        // The sheet's New Folder... makes the folder and chooses it.
        let newFolder = app.buttons["New Folder..."], name = app.textFields["Folder name"]
        tap(app.buttons["Move to Folder..."], until: newFolder, in: app, what: "Move to Folder...")
        tap(newFolder, until: name, in: app, what: "New Folder...")
        try type(Self.folder, intoFieldLabeled: "Folder name", in: app)
        app.buttons["Create"].tap()
        XCTAssertTrue(name.disappears(within: Self.patience), "New Folder never closed")
        app.buttons["Move"].tap()
        XCTAssertTrue(app.buttons["\(Self.folder), 1 book"].appears(within: Self.patience), "The book isn't in the folder")
        return app
    }

    override func walk() throws {
        try read("Delete Folder", showing: "Move Contents Out", partly: true, leavingBy: "Cancel") {
            try choose("Delete Folder...", of: Self.folder)
        }
        // The folder's name alone is the title of its own screen.
        try read("Folder", showing: Self.folder, partly: false, opening: { try tap("\(Self.folder), 1 book") }, closing: nil)
    }
}

/// The iPhone's Settings from top to bottom, and the pages and sheets of it that no other test reads whole.
final class PhoneSettingsScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        return app
    }

    override func walk() throws {
        try read("Settings", showing: "Settings", partly: false, showsAlready: true, opening: {}, closing: nil)
        try read("Shortcuts", showing: "Try a Double Press", partly: false, opening: {
            try pressInSettings("Shortcuts", until: app.navigationBars["Shortcuts"], in: app)
        }, closing: { try self.goBack(to: "Settings") })
        try read("Reading Statistics", showing: "Listening Time", partly: true, opening: {
            try pressInSettings("Reading Statistics", until: app.navigationBars["Reading Statistics"], in: app)
        }, closing: { try self.goBack(to: "Settings") })
        try read("Views", showing: "New View…", leavingBy: "Close") { try openViews() }
        try read("New View", showing: "Add Condition", leavingBy: "Cancel", "Close") {
            try openViews()
            try tap("New View…")
        }
        try read("Edit View, with a condition", showing: "Remove condition 1", leavingBy: "Cancel", "Close") {
            try openViews()
            try found(button(beginning: "Unopened", in: app), "view Unopened").tap()
            try tap("Edit…")
        }
    }

    /// Opens the list of the Library's views.
    private func openViews() throws { try pressInSettings("Views", until: app.buttons["New View…"], in: app) }
}

/// A feed's episodes on the iPhone, and an episode's description.
final class PhoneFeedScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication {
        let app = try launchWithTheStandInFeed()
        try subscribeToTheStandInFeed(in: app).tap()
        XCTAssertTrue(button(beginning: StandInFeed.newestEpisode, in: app).appears(within: Self.patience), "No episode in the feed")
        return app
    }

    override func walk() throws {
        try read("Episode description", showing: "Description of \(StandInFeed.newestEpisode)", leavingBy: "Close") {
            try choose("Show Description…", of: StandInFeed.newestEpisode)
        }
    }
}

/// The sheets of the iPhone's audio editor.
final class PhoneAudioEditorScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication { try launchIntoTheEditor() }

    override func walk() throws {
        for (button, title) in [("Insert Silence…", "Insert Silence"), ("Insert Chapter Marker…", "Insert Chapter Marker"),
                                ("Export…", "Export Audio")] {
            try read(title, showing: title, leavingBy: "Cancel") { try tap(button) }
        }
        try read("Audio Info", showing: "Audio Info", leavingBy: "Close") { try tap("Audio Info…") }
        try read("Markers and Pauses", showing: "Markers and Pauses", leavingBy: "Close") {
            try tap("Add Marker")
            try tap("Markers and Pauses…")
        }
        try read("Rename a marker", showing: "Save Name", leavingBy: "Cancel", "Close") {
            try tap("Markers and Pauses…")
            try found(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rename'")).firstMatch, "Rename").tap()
        }
    }
}
