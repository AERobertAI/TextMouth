import Foundation
import TextMouthBase
import TextMouthSearch

// MARK: - A Library Row as Search Library Reads It

extension LibrarySearchBook {
    /// The pointer is written atomically. Take its identity on both sides
    /// of the read so no search can put yesterday's text under today's key.
    /// Ignore a replaced book's old pointer and a deliberate deletion.
    func searchPointer() -> (pointer: StorePointer, version: ContentFileIdentity)? {
        guard let packageURL else { return nil }
        let url = packageURL.appendingPathComponent(StorePointer.fileName)
        return DatalessFiles.withoutDownloading {
            guard let version = ContentFileIdentity(of: url),
                  let pointer = StoreFetch.storedPointer(in: packageURL),
                  pointer.bookID == id, pointer.formatVersion == SyncFormats.currentVersion,
                  pointer.recording == nil, pointer.arriving == nil,
                  pointer.deleted?[contentURL.lastPathComponent] == nil,
                  pointer.files.isEmpty || pointer.files.contains(where: { !$0.onThisDevice }),
                  version == ContentFileIdentity(of: url) else { return nil }
            return (pointer, version)
        }
    }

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
