import XCTest

/// An audiobook's window and sheets, and the audio editor with everything that opens from it.
final class AudioScreens: ScreenWalk {
    /// An audiobook with three chapters, one of three files, and one with a transcript beside it.
    private static let chapters = "format-samples/m4b-chapters/three-tones.m4b"
    private static let tracks = "format-samples/m3u/playlist.m3u"
    private static let transcribed = "format-samples/vtt/tone4.wav"

    override func walk() throws {
        add(Self.chapters)
        try readBook()
        try readTranscript()
        try readEditor()
    }

    /// The audiobook's window, its chapters, and the sheets that differ from a text book's.
    private func readBook() throws {
        try readFrontWindow("Audiobook") { openBook() }
        try read("Chapters of an audiobook", showing: "Headings") {
            openBook()
            key("h", [.command, .shift])
        }
        try read("Book Settings of an audiobook", showing: "Edit Details…") {
            openBook()
            key("i", .command)
        }
        try read("Edit Details of an audiobook", showing: "Artist or author", closing: .escape(2)) {
            openBook()
            key("i", .command)
            press("Edit Details…")
        }
        try read("Export an audiobook", showing: "Choose Folder…") {
            openBook()
            menu("File", "Export…")
            checkEveryBox()
        }
    }

    /// The sheets that make a transcript and clean one up.
    private func readTranscript() throws {
        let title = add(Self.chapters)
        try read("Transcribe Audio", showing: "Transcribe \(title)") {
            openBook()
            menu("Book", "Transcribe Audio…")
        }
        try readFrontWindow("Audiobook with a transcript") { showReader(of: Self.transcribed) }
        try read("Clean Up Transcript", showing: "Clean Up the Transcript of", partly: true) {
            showReader(of: Self.transcribed)
            menu("Book", "Clean Up Transcript (Experimental)…")
        }
        try read("Delete Transcript", showing: "Delete the Transcript of", partly: true) {
            showReader(of: Self.transcribed)
            menu("Book", "Delete Transcript…")
        }
    }

    /// The editor's window, each of its sheets, and the question which of several files to edit.
    private func readEditor() throws {
        try read("Track to Edit", showing: "Track") {
            showReader(of: Self.tracks)
            menu("Book", "Edit Audio…")
        }
        try readFrontWindow("Audio Editor") { openEditor() }
        for (name, button) in [
            ("Go to Time", "Go to Time…"), ("Insert Silence", "Insert Silence…"), ("Insert Chapter Marker", "Insert Chapter Marker…"),
            ("Apply Filter", "Apply Filter…"), ("Export Audio", "Export…"), ("Audio Info", "Audio Info…"),
        ] {
            try read(name, showing: name) {
                openEditor()
                press(button)
            }
        }
        try read("Markers and Pauses", showing: "Markers and Pauses") {
            openEditor()
            press("Add Marker")
            pause(1)
            press("Markers and Pauses…")
        }
        try read("Rename a marker", showing: "Save Name", closing: .escape(2)) {
            openEditor()
            press("Markers and Pauses…")
            press("Rename", partly: true)
        }
    }

    /// Has the audiobook's window in front.
    private func openBook() { showReader(of: Self.chapters) }

    /// Has the audiobook open in the editor, which takes its window's place.
    private func openEditor() {
        let editor = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Edit Audio: '")).firstMatch
        if editor.exists { return }
        openBook()
        menu("Book", "Edit Audio…")
        XCTAssertTrue(editor.waitForExistence(timeout: Self.patience), "No audio editor")
    }
}
