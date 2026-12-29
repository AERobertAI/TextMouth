import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Naming a Library Book's Chapters Afterwards (FMT63, D3)

/// The changes Book Settings makes to the chapter names of a talking book
/// that is already in the library: naming its placeholder chapters from the
/// speech (`ChapterNaming`, as the import does), and putting the book's own
/// names back. Only the names change, in manifest.json
/// (`AudioSegment.title`, `bookTitle`, `heardTitle`); the clips, the pages,
/// the places and the bookmarks stay.
enum ChapterRenaming {
    /// A talking book's manifest, as it is on this device.
    struct Read: Sendable {
        /// Where manifest.json is.
        let location: AudioManifestLocation
        /// Its sections.
        let sections: [AudioSegment]
        /// The language it gives, or nil for a book made before it was kept.
        let language: String?
        /// Which copy the listener asked us to hear or restore.
        let sourceDigest: String

        /// The folder its sections' files are named from.
        var audioDirectory: URL { location.url.deletingLastPathComponent() }
    }

    /// What Book Settings can do for a book.
    struct Offer: Equatable, Sendable {
        /// Whether a chapter has a placeholder name the speech may replace.
        let canName: Bool
        /// Whether a chapter has a name heard in the audio to give up.
        let canRestore: Bool
    }

    /// The manifest of `book` as a talking book's, or nil for any other book,
    /// and while its manifest or a track is only in the cloud (FR02), which
    /// is never downloaded for a look. Reads off the main thread.
    static func read(_ book: Book, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Read? {
        let folder = book.bookFileURL
        guard book.format.isAudio, !book.isFeedItem, folder.isFolder, !isDataless(folder),
              let location = AudioManifestLocation.find(in: folder), !isDataless(location.url),
              let manifest = (try? DatalessFiles.withoutDownloading { try Data(contentsOf: location.url) })
                  .flatMap({ try? AudioManifest.decoded(from: $0) }),
              let sections = manifest.segments, !sections.isEmpty,
              let tracks = try? DatalessFiles.withoutDownloading({ try AudioBookParser.trackPaths(in: folder, scan: .package) }),
              !BookManifestEditSessions.hasTrackOnlyInCloud(tracks, of: book, isDataless: isDataless) else { return nil }
        return Read(location: location, sections: sections, language: manifest.language, sourceDigest: book.md5Hash)
    }

    /// What can be done for the book `read` describes, whose chapters are
    /// heard in `language`; nil when there is nothing to do either way.
    static func offer(for read: Read, language: String) -> Offer? {
        let canName = !ChapterNaming.candidates(
            in: read.sections, language: language, audioDirectory: read.audioDirectory, fromSectionStarts: true
        ).isEmpty
        let canRestore = read.sections.contains(where: hasNameToRestore)
        return canName || canRestore ? Offer(canName: canName, canRestore: canRestore) : nil
    }

    /// Whether `section` shows a name heard in its audio: one a naming gave
    /// it, not typed over since. A section named before the heard name was
    /// kept counts as heard.
    private static func hasNameToRestore(_ section: AudioSegment) -> Bool {
        section.bookTitle != nil && (section.heardTitle == nil || section.title == section.heardTitle)
    }

    /// `sections` with the book's own names in place of the names heard. A
    /// name typed over a heard one stays, with the book's beside it.
    static func restoringBookNames(_ sections: [AudioSegment]) -> [AudioSegment] {
        sections.map { section in
            guard hasNameToRestore(section), let own = section.bookTitle else { return section }
            var restored = section
            restored.title = own
            restored.bookTitle = nil
            restored.heardTitle = nil
            return restored
        }
    }

    /// Writes into `read`'s manifest the names that `renamed` changed, each
    /// only where the manifest still has the name it had when it was read, so
    /// a name changed meanwhile (typed, or sent by another device) is kept,
    /// and every other key of the file with it. Then takes the manifest as
    /// the book's arrangement, the one take of an edited manifest, which
    /// commits the new headings to the book's record. Runs on the manifest
    /// sessions' queue, as storage work.
    /// - Returns: The edit for the library and the open readers and the
    ///   number of names written, or nil when no name was left to change.
    /// - Throws: why the manifest could not be written, or the take refused it.
    static func write(
        _ renamed: [AudioSegment],
        over read: Read,
        of book: Book,
        sessions: BookManifestEditSessions = .shared
    ) throws -> (edit: BookManifestEdit, count: Int)? {
        try sessions.boundary.perform(.contentAnalysis) { _ in
            let current = sessions.boundary.rebasedToCurrent(book)
            // Replace Existing keeps the ID. Even the same track names and
            // times can describe a new recording, and its record can arrive
            // before its library row.
            guard current.md5Hash == read.sourceDigest,
                  current.ownStoredRecord()?.metadata.md5Hash == read.sourceDigest else { return nil }
            guard let location = AudioManifestLocation.find(in: current.bookFileURL) else {
                throw CocoaError(.fileNoSuchFile)
            }
            // A replacement can have the same numbered headings. Compare
            // the audio as well, and hold this reading through the write.
            let bytes = try Data(contentsOf: location.url)
            guard let sections = (try? AudioManifest.decoded(from: bytes))?.segments,
                  sections.elementsEqual(read.sections, by: { $0.clips == $1.clips }) else { return nil }
            var count = 0
            let written = try BookManifestFile.change(
                manifestAt: location, of: current.id, sessions: sessions, ifStill: bytes
            ) { object in
                let key = AudioManifest.CodingKeys.segments.rawValue
                guard var rows = object[key] as? [[String: Any]], rows.count == read.sections.count else { return }
                // Even with the same displayed name, the book's own name
                // or the clip the listener heard may have changed meanwhile.
                for (index, (old, new)) in zip(read.sections, renamed).enumerated()
                where old.title != new.title && sections[index] == old {
                    rows[index]["title"] = new.title
                    rows[index]["bookTitle"] = new.bookTitle
                    rows[index]["heardTitle"] = new.heardTitle
                    count += 1
                }
                object[key] = rows
            }
            guard written else { return nil }
            let data = try Data(contentsOf: location.url)
            switch BookManifestEditSessions.take(
                current, manifestAt: location, digest: FingerprintHasher.md5.digestOfData(data), owed: [], renamingSections: true
            ) {
            case .adopted(let edit):
                return (edit, count)
            case .refused(let problem, _):
                throw LibraryEditFailure(message: problem)
            case .unchanged, .inCloud, .missing:
                return nil
            }
        }
    }
}
