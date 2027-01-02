import XCTest

/// An audiobook's window and sheets, and the audio editor with everything that opens from it.
final class AudioScreens: ScreenWalk {
    /// An audiobook with three chapters, one of three files, and one with a transcript beside it.
    private static let chapters = "format-samples/m4b-chapters/three-tones.m4b"
    private static let tracks = "format-samples/m3u/playlist.m3u"
    private static let transcribed = "format-samples/vtt/tone4.wav"

    override func walk() throws {
        try readBook()
        try readTranscript()
        try readEditor()
    }

    /// The audiobook's window, its chapters, and the sheets that differ from a text book's.
    private func readBook() throws {
        try readFrontWindow("Audiobook") { try openBook() }
        try read("Chapters of an audiobook", showing: "Back to Book") {
            try openBook()
            key("h", [.command, .shift])
        }
        try read("Book Settings of an audiobook", showing: "Edit Details…") {
            try openBook()
            key("i", .command)
        }
        try read("Edit Details of an audiobook", showing: "Artist or author", closing: .escape(2)) {
            try openBook()
            key("i", .command)
            try press("Edit Details…")
        }
        try read("Export an audiobook", showing: "Share or save") {
            try openBook()
            try menu("File", "Export…")
            try checkEveryBox()
        }
    }

    /// The sheets that make a transcript and clean one up.
    private func readTranscript() throws {
        let title = try add(Self.chapters)
        try read("Transcribe Audio", showing: "Transcribe \(title)") {
            try openBook()
            try menu("Book", "Transcribe Audio…")
        }
        try once("a transcript") {
            try showReader(of: Self.transcribed)
            // The file beside the audio is attached once the book is in the library, and the row says so then.
            let transcribed = library.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Transcribed'"))
            try found(transcribed.firstMatch, "row that says Transcribed", within: Self.patience)
        }
        try readFrontWindow("Audiobook with a transcript") { try showReader(of: Self.transcribed) }
        try read("Clean Up Transcript", showing: "Clean Up the Transcript of", partly: true) {
            try showReader(of: Self.transcribed)
            try menu("Book", "Clean Up Transcript (Experimental)…")
        }
        try read("Delete Transcript", showing: "Delete the Transcript of", partly: true) {
            try showReader(of: Self.transcribed)
            try menu("Book", "Delete Transcript…")
        }
    }

    /// The editor's window, each of its sheets, and the question which of several files to edit.
    private func readEditor() throws {
        try read("Track to Edit", showing: "Track") {
            try showReader(of: Self.tracks)
            try menu("Book", "Edit Audio…")
        }
        try readFrontWindow("Audio Editor") { try openEditor() }
        for (name, button) in [
            ("Go to Time", "Go to Time…"), ("Insert Silence", "Insert Silence…"), ("Insert Chapter Marker", "Insert Chapter Marker…"),
            ("Apply Filter", "Apply Filter…"), ("Export Audio", "Export…"), ("Audio Info", "Audio Info…"),
        ] {
            try read(name, showing: name) {
                try openEditor()
                try press(button)
            }
        }
        try read("Markers and Pauses", showing: "Markers and Pauses") {
            try openEditor()
            try press("Add Marker")
            pause(1)
            try press("Markers and Pauses…")
        }
        try read("Rename a marker", showing: "Save Name", closing: .escape(2)) {
            try openEditor()
            try press("Markers and Pauses…")
            try press("Rename", partly: true)
        }
    }

    /// Has the audiobook's window in front.
    private func openBook() throws { try showReader(of: Self.chapters) }

    /// Has the audiobook open in the editor, which takes its window's place.
    private func openEditor() throws {
        let editor = app.windows.matching(NSPredicate(format: "title BEGINSWITH 'Edit Audio: '")).firstMatch
        if editor.exists { return }
        try openBook()
        try menu("Book", "Edit Audio…")
        try found(editor, "audio editor", within: Self.patience)
    }
}
