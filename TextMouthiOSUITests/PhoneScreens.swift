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
        try read("Views of the Library", showing: "Cancel", leavingBy: "Cancel") { try tap("Library view") }
        try read("Orders of the Library", showing: "Cancel", leavingBy: "Cancel") {
            try found(button(beginning: "Sort books by", in: app), "Sort books by").tap()
        }
        try read("New Folder", showing: "New Folder", leavingBy: "Cancel") { try tap("Create new folder") }
        try read("Rename Folder", showing: "Rename Folder", leavingBy: "Cancel") { try choose("Rename Folder...", of: Self.folder) }
        try read("Move Folder", showing: "Move \"\(Self.folder)\"", leavingBy: "Cancel") {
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
        try read("Move Contents Out", showing: "Destination for folder contents", partly: false, opening: {
            try choose("Delete Folder...", of: Self.folder)
            try tap("Move Contents Out")
        }, closing: {
            // By its name: the first button of all bars is the library's, behind the sheet.
            self.app.buttons["BackButton"].tap()
            try self.tap("Cancel")
        })
        // The folder's name stands in the library's row too, but only its own screen has a way back.
        try read("Folder", showing: "BackButton", partly: false, opening: { try tap("\(Self.folder), 1 book") }, closing: nil)
    }
}

/// The iPhone's Settings from top to bottom, and the pages and sheets of it that no other test reads whole.
final class PhoneSettingsScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication {
        // The file that Import OPML… would have been given by the system's picker.
        let feed = "<outline text=\"Interviews\" type=\"rss\" xmlUrl=\"\(StandInFeed.address)\"/>"
        let list = try writeFileToSend(named: "Feeds.opml", data: Data("<opml version=\"2.0\"><body>\(feed)</body></opml>".utf8))
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_UI_OPML": list])
        openSettings(in: app)
        return app
    }

    override func walk() throws {
        try read("Settings", showing: "Settings", partly: false, showsAlready: true, opening: {}, closing: nil)
        try read("Shortcuts", showing: "Try a Double Press", partly: false, opening: {
            try pressInSettings("Shortcuts", until: app.navigationBars["Shortcuts"], in: app)
        }, closing: { try self.goBack(to: "Settings") })
        try read("Keys of a command", showing: "Add shortcut", partly: true, opening: {
            try pressInSettings("Shortcuts", until: app.navigationBars["Shortcuts"], in: app)
            try found(button(beginning: "Play / Pause", in: app), "Play / Pause").tap()
        }, closing: {
            try self.goBack(to: "Shortcuts")
            try self.goBack(to: "Settings")
        })
        try read("Import Subscriptions", showing: "Import Subscriptions", leavingBy: "Cancel") {
            try pressInSettings("Import OPML…", until: app.navigationBars["Import Subscriptions"], in: app)
        }
        try read("Views", showing: "New View…", leavingBy: "Close") { try openViews() }
        try read("New View", showing: "New View", leavingBy: "Cancel", "Close") {
            try openViews()
            try tap("New View…")
        }
        try read("Edit View, with a condition", showing: "Edit Unopened", leavingBy: "Cancel", "Close") {
            try openViews()
            try found(button(beginning: "Unopened", in: app), "view Unopened").tap()
            try tap("Edit…")
        }
        try read("Reading Statistics", showing: "Listening Time", partly: true, opening: {
            try pressInSettings("Reading Statistics", until: app.navigationBars["Reading Statistics"], in: app)
        }, closing: { try self.goBack(to: "Settings") })
    }

    /// Opens the list of the Library's views.
    private func openViews() throws { try pressInSettings("Views", until: app.buttons["New View…"], in: app) }
}

/// The lists of choices that the iPhone's Settings opens, each by its row's spoken name.
final class PhoneChoiceScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication {
        let app = try launch(sendingTheBook: false)
        openSettings(in: app)
        return app
    }

    override func walk() throws {
        // In the order of the page, so that each row is near the one before.
        try readChoices(leavingBy: "Cancel", of: ["Voice language", "Select voice"])
        try readChoices(leavingBy: "Done", of: ["Navigation unit for text books", "Navigation unit for audiobooks"])
        try readChoices(leavingBy: "Cancel", of: [
            "Rewind on resume unit", "End of book behavior", "Book content height", "Braille code", "Braille file characters",
            "Transcription language", "Original audio", "Interface Language",
        ])
    }

    /// Reads what each of `rows` opens, which `button` alone closes.
    private func readChoices(leavingBy button: String, of rows: [String]) throws {
        for row in rows {
            try read(row, showing: button, leavingBy: button) { try pressInSettings(row, until: app.buttons[button], in: app) }
        }
    }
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
        try read("Episode description", showing: "Description of", partly: true, leavingBy: "Close") {
            try choose("Show Description…", of: StandInFeed.newestEpisode)
        }
    }
}

/// A bookmark's note on the iPhone, and the list of the keys that the reader answers to.
final class PhoneReaderScreens: PhoneScreenWalk {
    override func launchTheGroup() throws -> XCUIApplication {
        try launchIntoTheReader(environment: ["TEXTMOUTH_UI_KEYBOARD": "1"])
    }

    override func walk() throws {
        try read("Bookmark note", showing: "Bookmark note", leavingBy: "Cancel", "Done") {
            _ = try openReaderSheet("Bookmarks", titled: "Bookmarks", waitingFor: "Done", in: app)
            try tap("Add Bookmark")
        }
        // With Command held, a slash lists the keys.
        try read("Keys of the reader", showing: "Shortcuts", leavingBy: "Close") { typeCommandKey("/", in: app) }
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
