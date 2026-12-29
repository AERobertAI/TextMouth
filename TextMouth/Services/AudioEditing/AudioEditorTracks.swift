import Foundation
import TextMouthBase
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

    /// The reader can still play files in Finder order when the manifest
    /// is damaged. Never edit on that assumption, or when the index still
    /// expects sections and the manifest has disappeared. Keep the very
    /// bytes decoded for comparison with the eventual save.
    static func manifest(
        in folder: URL, package: URL
    ) throws -> (manifest: AudioManifest, location: AudioManifestLocation, bytes: Data)? {
        guard !FileImportService.isSymbolicLink(package), !FileImportService.isSymbolicLink(folder)
        else { throw AudioEditError.fileOutsidePackage }
        var found: (AudioManifest, AudioManifestLocation, Data)?
        // Check the expected name itself, even when a dangling link
        // would make the reader's search report no manifest at all.
        let location = AudioManifestLocation.find(in: folder) ?? .forNewManifest(in: folder)
        if try AudioEditPackage.hasLocalFile(at: location.url) {
            guard let bytes = try? Data(contentsOf: location.url),
                  let manifest = try? AudioManifest.decoded(from: bytes) else { throw AudioEditError.sectionTiming }
            found = (manifest, location, bytes)
            if manifest.segments?.isEmpty == false { return found }
        }
        let saved = DatalessFiles.withoutDownloading { try? BookInfo.load(from: package).contentIndex?.audioLayout }
        guard saved != .segmented else { throw AudioEditError.sectionTiming }
        return found
    }

    /// The tracks of `book`, read from its package; for a book kept in one
    /// file, `.oneFile`. A folder's tracks are arranged as the reader's parse
    /// arranges them (`AudioTrackPlan`), by its manifest wherever it lies,
    /// inside the folder's one folder too (`AudioManifest.read(inAudioFolder:)`),
    /// so the chooser lists the reader's headings, in their order (FR17).
    /// Reads the file system: call it off the main thread.
    /// - Throws: the folder's read errors.
    static func of(_ book: Book) throws -> AudioEditorTracks {
        let folder = book.bookFileURL
        guard folder.isFolder else { return .oneFile }
        let found = try manifest(in: folder, package: book.tmbDirectory)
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
        // Sections can return to the same file. Offer it once at its
        // first appearance, distinguishing identical names on two discs.
        if let found, let sections = found.manifest.segments, !sections.isEmpty {
            var seen = Set<String>()
            let files = sections.flatMap(\.clips).map(\.file).filter { seen.insert($0).inserted }
            let titles = Dictionary(grouping: files, by: AudioTrackPlan.fileTitle(of:))
            return .tracks(try files.map { name in
                let relative = found.location.path(ofTrackNamed: name)
                guard let path = packagePaths[relative] else { throw AudioEditError.sectionTiming }
                let title = AudioTrackPlan.fileTitle(of: name)
                return AudioEditorTrack(path: path, title: titles[title]?.count == 1 ? title : name)
            })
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
