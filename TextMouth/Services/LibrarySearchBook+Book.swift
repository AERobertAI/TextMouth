import Foundation
import TextMouthSearch

// MARK: - A Library Row as Search Library Reads It

extension LibrarySearchBook {
    /// The search's view of `book`, a library row: its content.md and its
    /// package, where the reader finds them. It is the app's, beside the
    /// search engine rather than in it, since only the app knows `Book`.
    init(_ book: Book) {
        let package = book.tmbDirectory
        self.init(
            id: book.id,
            title: book.title,
            author: book.author,
            contentURL: TextMouthPaths.contentMarkdownPath(in: package),
            packageURL: book.tmbDirectoryName.isEmpty ? nil : package,
            isAudiobook: book.format.isAudio
        )
        tableReading = book.tableReading
        // Where a transcript's audio is looked at before its matches are
        // given times (DR04). An explicit directory hint avoids a file
        // lookup per audiobook on the main actor. The index later tells
        // TranscriptionPlan when to treat this path as a folder.
        audioURL = book.format.isAudio ? URL(fileURLWithPath: book.filePath, isDirectory: false) : nil
    }
}
