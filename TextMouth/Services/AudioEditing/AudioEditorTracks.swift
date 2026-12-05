import Foundation
import TextMouthParsers

// MARK: - A Book's Tracks

/// One audio file of a book of several tracks, as the editor offers it.
struct AudioEditorTrack: Equatable, Hashable, Sendable {
    /// The file's path inside the book's package: "audio/Disc 2/03.mp3".
    let path: String
    /// The track's name: its chapter title from the book's manifest, or
    /// else its file's name without the extension, as the reader names it.
    let title: String
}

/// What a book's audio is, as far as the editor is concerned.
enum AudioEditorTracks: Equatable, Sendable {
    /// One file: the book's own.
    case oneFile
    /// A folder of tracks, in the order the book plays them.
    case tracks([AudioEditorTrack])
    /// A folder whose manifest plays sections that are stretches of its
    /// tracks, which an edit to a track would move: not editable yet.
    case sections

    /// The tracks of `book`, read from its package; for a book kept in one
    /// file, `.oneFile`. A folder's tracks are arranged as the reader's parse
    /// arranges them (`AudioTrackPlan`), by its manifest wherever it lies,
    /// inside the folder's one folder too (`AudioManifest.read(inAudioFolder:)`),
    /// so the chooser lists the reader's headings, in their order (FR17).
    /// Reads the file system: call it off the main thread.
    /// - Throws: the folder's read errors.
    static func of(_ book: Book) throws -> AudioEditorTracks {
        let folder = book.bookFileURL
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            return .oneFile
        }
        let found = AudioManifest.read(inAudioFolder: folder)
        if let segments = found?.manifest.segments, !segments.isEmpty {
            return .sections
        }
        // Each track by its path from the folder, as the parse names it,
        // and by its path inside the package, as the edit history does.
        let package = book.tmbDirectory
        let files = try AudioBookParser.audioFiles(in: folder, scan: .package)
        var packagePaths: [String: String] = [:]
        for file in files {
            guard let path = AudioEditPackage.path(of: file, in: package),
                  let name = AudioEditPackage.path(of: file, in: folder) else { continue }
            packagePaths[name] = path
        }
        // The manifest names each track from the folder holding it.
        let names = packagePaths.keys.map { found?.location.name(ofTrackAt: $0) ?? $0 }
        let plan = AudioTrackPlan(arranging: names, by: found?.manifest)
        return .tracks(plan.tracks.compactMap { track in
            let pathInFolder = found?.location.path(ofTrackNamed: track.name) ?? track.name
            guard let path = packagePaths[pathInFolder] else { return nil }
            return AudioEditorTrack(path: path, title: track.title)
        })
    }
}
