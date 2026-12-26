import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - An Audiobook's Audio in Another Format (FMT30)

extension BookExportService {
    // MARK: Planning

    /// The files that `item`, the audio of `book`, becomes by `conversion`:
    /// one, or one for each track. Each is made from the book's own audio (its
    /// one file, or its folder of tracks), and one of a single track names
    /// that track in its conversion. A joined book is named after the book,
    /// "Moby-Dick.m4b"; a track keeps the name Export copies it under, with
    /// the format's extension.
    static func convertedAudioFiles(
        of item: BookExportItem, for book: Book, by conversion: AudioExportConversion
    ) -> [BookExportFile] {
        let audio = book.bookFileURL
        let details = ExportBookDetails(book)
        /// The file planned under `name`, of `bytes` bytes of the book's audio, made by `one`.
        func planned(_ name: String, bytes: Int64, by one: AudioExportConversion) -> BookExportFile {
            BookExportFile(source: .converted(from: audio, book: details, by: .audio(one)), path: one.fileName(name), byteCount: bytes)
        }
        guard !conversion.makesOneFile(of: item) else {
            guard let name = item.folderName ?? item.files.first.map({ ($0.path as NSString).deletingPathExtension }) else { return [] }
            return [planned(name, bytes: item.byteCount, by: conversion)]
        }
        return item.files.map { file in
            var one = conversion
            one.track = String(file.source.url.path.dropFirst(audio.path.count + 1))
            return planned((file.path as NSString).deletingPathExtension, bytes: file.byteCount, by: one)
        }
    }

    /// The books of `offers` whose audio can be exported but lacks tracks,
    /// each with the names of the files that are missing (B301).
    static func booksMissingTracks(_ offers: [BookExportOffer]) -> [(book: Book, tracks: [String])] {
        offers.compactMap { offer in
            guard let audio = offer.item(.audio), !audio.isInCloud, !audio.missingTracks.isEmpty else { return nil }
            return (offer.book, audio.missingTracks.map { ($0 as NSString).lastPathComponent })
        }
    }

    /// The tracks that an export of the audio of `offers` is without, each a
    /// failure the listener hears with the export's end, whether the tracks
    /// are copied (B301) or converted each on its own: a joined file is
    /// refused instead as it is made
    /// (`audioSource(at:conversion:title:access:)`). With several books, each
    /// is named with its book.
    static func missingTracks(
        _ offers: [BookExportOffer], kinds: Set<BookExportKind>, conversions: [BookExportKind: BookExportConversion]
    ) -> [BookExportFailure] {
        guard kinds.contains(.audio) else { return [] }
        // A joined file reports missing tracks as it is written. If the
        // folder is empty no file was planned, so report those here too.
        let reporting: [BookExportOffer]
        if case .audio(let conversion)? = conversions[.audio], conversion.joinsTracks {
            reporting = offers.filter { $0.item(.audio)?.hasOnlyMissingTracks == true }
        } else {
            reporting = offers
        }
        return booksMissingTracks(reporting).flatMap { book, tracks in
            tracks.map { track in
                let error = AudioExportError.missingTrack(track)
                let name = offers.count > 1 ? "\(fileNameStem(for: book.title))/\(track)" : track
                return BookExportFailure(name: name, reason: error.localizedDescription, logReason: error.logDescription)
            }
        }
    }

    /// The audio files of a book's folder of tracks, found by the names its
    /// index gives them. A DAISY book can name `Track01.MP3` and hold
    /// `track01.mp3`. Only the disk can say whether those are the same file.
    struct ListedTracks {
        /// Paths as listed, and the spelling on disk for each name.
        let paths: [String]
        private let exact: [String: String]
        private let candidates: [String: [String]]
        private let sameFile: (String, String) -> Bool

        /// With no way to verify another spelling, accept exact names only.
        init(_ paths: [String], sameFile: @escaping (String, String) -> Bool = { _, _ in false }) {
            self.paths = paths
            exact = Dictionary(paths.map { ($0, $0) }) { first, _ in first }
            candidates = Dictionary(grouping: paths, by: FolderPathEquivalence.caseInsensitive.comparisonKey(for:))
            self.sameFile = sameFile
        }

        /// An exact name always wins. Never assign a chapter on the strength
        /// of a case fold alone, or choose between two possible tracks (B301).
        func file(named path: String) -> String? {
            if let found = exact[path] { return found }
            let key = FolderPathEquivalence.caseInsensitive.comparisonKey(for: path)
            guard let matches = candidates[key], matches.count == 1,
                  let found = matches.first, sameFile(path, found) else { return nil }
            return found
        }
    }

    /// The audio files `index` names that are not among `listed`, the files
    /// of the book's folder of tracks, each once, by their paths inside it.
    static func missingTracks(listed: ListedTracks, index: BookContentIndex?) -> [String] {
        var told: Set<String> = []
        return namedAudioFiles(of: index).map(\.path).filter { told.insert($0).inserted && listed.file(named: $0) == nil }
    }

    // MARK: Reading the Book

    /// The audio that `conversion` makes one file of, from the book whose
    /// audio is at `audio`, its one file or its folder of tracks inside its
    /// package, called `title`: the tracks in the order the book plays them,
    /// whole, and the headings where they begin, sections of a manifest too
    /// (DR30). A track that no heading names has its own file's name as its
    /// heading, so a joined file has a chapter for each track. Nothing is
    /// downloaded.
    /// - Throws: `AudioExportError.missingTrack` for a track the book names
    ///   and hasn't got, but for the file of one other track; the error
    ///   reading the package or listing the folder.
    static func audioSource(
        at audio: URL, conversion: AudioExportConversion, title: String, access: MaintenanceFileAccess
    ) throws -> AudioExportSource {
        let package = audio.deletingLastPathComponent()
        let index = (try? access.read(package) { try BookInfo.load(from: package) })?.contentIndex
        guard isFolder(audio) else {
            // A book whose headings can't be read keeps the chapters its file has.
            let starts = try index.map { try headingStarts(of: $0, audio: audio, access: access) } ?? []
            return AudioExportSource(
                folder: package,
                tracks: [AudioExportSource.Track(path: audio.lastPathComponent, byteCount: byteCount(of: audio))],
                headings: zip(index?.chapters ?? [], starts).map { AudioExportSource.Heading(title: $0.title, track: 0, start: $1) },
                title: title
            )
        }

        let listed = try access.read(audio) { try audioFiles(in: audio) }
        let ordered = audioFileOrder(listed: listed, index: index)
        if conversion.track == nil, let missing = missingTracks(listed: listed, index: index).first {
            throw AudioExportError.missingTrack((missing as NSString).lastPathComponent)
        }
        let all = ordered.map { AudioExportSource.Track(path: $0.path, byteCount: byteCount(of: audio.appendingPathComponent($0.path))) }
        // The place of the file's first track among the book's: the one asked for, or the book's first.
        let first = try conversion.track.map { path in
            guard let place = ordered.firstIndex(where: { $0.path == path }) else {
                throw AudioExportError.missingTrack((path as NSString).lastPathComponent)
            }
            return place
        } ?? 0
        let tracks = conversion.track == nil ? all : [all[first]]

        /// The heading a track has when no section starts in it.
        func fileName(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        let places = Dictionary(tracks.enumerated().map { ($1.path, $0) }) { place, _ in place }
        let starts = try index.map { try headingStarts(of: $0, audio: audio, access: access) } ?? []
        var headings = zip(index?.chapters ?? [], starts).compactMap { chapter, start -> AudioExportSource.Heading? in
            guard let place = chapter.audioFilePath.flatMap(listed.file(named:)).flatMap({ places[$0] }) else { return nil }
            return AudioExportSource.Heading(title: chapter.title, track: place, start: start)
        }
        if conversion.track == nil {
            // A section can continue into a second file without starting
            // there. That file has a title for naming it, but no marker yet.
            let marked = Set(headings.map(\.track))
            headings += ordered.enumerated().filter { !marked.contains($0.offset) }.map {
                AudioExportSource.Heading(title: fileName($1.path), track: $0, start: 0)
            }
        }
        return AudioExportSource(
            folder: audio,
            tracks: tracks,
            headings: headings,
            title: conversion.track == nil ? title : ordered[first].title?.nonBlank ?? fileName(ordered[first].path),
            bytesToFollow: conversion.track == nil ? 0 : all.dropFirst(first + 1).reduce(0) { $0.clampedPlus($1.byteCount) }
        )
    }

    // MARK: Writing

    /// Makes `target` of the audio at `audio`, a book's one file or its folder
    /// of tracks, as `conversion` asks (`AudioExportJob`), tagged with the
    /// book's title and author, and the narrator, series, and number the
    /// library knows, telling `progress` how far it is. It is made as every
    /// exported file is, in a scratch folder, and delivered once whole. A Mac
    /// left idle stays awake for it, as for a speech export.
    /// - Returns: The chapters it couldn't hold; nil when it has them all.
    /// - Throws: as `AudioExportJob.run` and `audioSource` do.
    static func writeConvertedAudio(
        _ audio: URL,
        book: ExportBookDetails,
        by conversion: AudioExportConversion,
        to target: URL,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation,
        environment: SpeechExportEnvironment,
        delivery: BookExportDelivery,
        progress: @escaping @Sendable (Double) -> Void
    ) throws -> BookExportChapterLoss? {
        let package = audio.deletingLastPathComponent()
        let source = try audioSource(at: audio, conversion: conversion, title: book.title, access: access)
        let details = try? access.read(package) { try BookInfo.load(from: package) }.metadata.details
        var chapters: (kept: Int, total: Int)?
        try writeThroughScratchFile(to: target, cancellation: cancellation, delivery: delivery) { scratch in
            chapters = try environment.power.whileHeld(reason: AudioExportJob.powerAssertionReason) {
                try AudioExportJob.run(
                    source,
                    as: conversion.format,
                    author: book.author,
                    details: details?.over(NamedDetails()) ?? NamedDetails(),
                    to: scratch,
                    room: AudioExportJob.Room(
                        target: target.deletingLastPathComponent(), copies: delivery.copies,
                        freeSpace: environment.freeSpace, sameVolume: environment.sameVolume
                    ),
                    cancellation: cancellation,
                    progress: progress
                )
            }
        }
        return chapters.map { BookExportChapterLoss(fileName: target.lastPathComponent, kept: $0.kept, total: $0.total) }
    }

    // MARK: Lists Beside It

    /// `entries`, the headings or bookmarks of the book whose audio is at
    /// `audio`, as they stand in the audio `conversion` makes, exported
    /// together with their list: in files of its format, and, for tracks
    /// joined into the file named after the book, `stem`, each later by the
    /// tracks before its own.
    /// - Throws: as `audioSource` and `AudioExportJob.starts` do.
    static func entries(
        _ entries: [ChapterListEntry],
        in conversion: AudioExportConversion,
        ofAudioAt audio: URL,
        stem: String,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation
    ) throws -> [ChapterListEntry] {
        guard isFolder(audio), conversion.joinsTracks else {
            return entries.map {
                ChapterListEntry(title: $0.title, file: conversion.fileName(($0.file as NSString).deletingPathExtension), start: $0.start)
            }
        }
        let source = try audioSource(at: audio, conversion: conversion, title: stem, access: access)
        let listed = try access.read(audio) { try audioFiles(in: audio) }
        let names = exportedTrackNames(listed: listed, index: savedContentIndex(inPackage: audio.deletingLastPathComponent(), access: access))
        // The names are in the tracks' own order, as `audioSource` has them.
        let starts = Dictionary(
            zip(names.map { "\(stem)/\($0.name)" }, try AudioExportJob.starts(of: source, cancellation: cancellation))
        ) { first, _ in first }
        return entries.map {
            ChapterListEntry(title: $0.title, file: conversion.fileName(stem), start: $0.start + (starts[$0.file] ?? 0))
        }
    }
}
