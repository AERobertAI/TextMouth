import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - An Audiobook's Audio in Another Format (FMT30)

extension BookExportService {
    // MARK: Planning

    /// The dialog refreshes books just before writing, after waiting for
    /// removals and checking the selection. Keep a fresh cloud refusal,
    /// but never accept a different recording or a different set of tracks
    /// just because the new listing found it. Each file will still be
    /// checked at its actual read. A moved book might no longer own its
    /// old path, so leave its audio and accompanying lists alone.
    static func keepingChosenAudio(
        in current: [BookExportOffer], from chosen: [BookExportOffer]
    ) -> (offers: [BookExportOffer], failures: [BookExportFailure]) {
        guard !chosen.isEmpty else { return (current, []) }
        let byID = Dictionary(chosen.map { ($0.book.id, $0) }) { first, _ in first }
        var failures: [BookExportFailure] = []
        let offers = current.map { fresh in
            guard let offered = byID[fresh.book.id], let original = offered.item(.audio),
                  !original.isInCloud, !fresh.isPackageInCloud,
                  fresh.item(.audio)?.isInCloud != true else { return fresh }
            /// The list items need the same file paths as the audio.
            func followsAudio(_ item: BookExportItem) -> Bool {
                item.kind == .audio || item.kind.writesChapterList
            }
            var items = fresh.items.filter { !followsAudio($0) }
            // The package tells us which index to use, independently
            // of the path to the recording inside it.
            if offered.book.fileLocation == fresh.book.fileLocation {
                items += offered.items.filter(followsAudio)
                items.sort { $0.kind.order < $1.kind.order }
            } else {
                let error = AudioExportError.changedSource(fresh.book.title)
                failures.append(BookExportFailure(
                    name: original.suggestedName, reason: error.localizedDescription, logReason: error.logDescription
                ))
            }
            return BookExportOffer(book: fresh.book, items: items, isPackageInCloud: false)
        }
        return (offers, failures)
    }

    /// Plan exactly the tracks the panel offered, in the same order. A
    /// separate conversion reads only that track, so its cloud check need
    /// not examine the entire folder for every file.
    static func convertedAudioFiles(
        of item: BookExportItem, for book: Book, by conversion: AudioExportConversion
    ) -> [BookExportFile] {
        let details = ExportBookDetails(book)
        /// One output, retaining the original name apart from its extension.
        func planned(
            _ name: String, from url: URL, bytes: Int64, source: AudioExportSource?, single: AudioExportSource.Track? = nil
        ) -> BookExportFile {
            var choice = conversion
            choice.source = source
            return BookExportFile(
                source: .converted(from: url, book: details, by: .audio(choice)),
                path: choice.fileName(name), byteCount: bytes, audioTrack: single
            )
        }
        if let source = item.audioSource, let folder = item.folderName {
            if conversion.joinsTracks {
                return [planned(folder, from: source.folder, bytes: item.byteCount, source: source)]
            }
            return zip(source.tracks, source.separateTracks()).map { track, one in
                planned((track.name as NSString).deletingPathExtension, from: source.url(of: track), bytes: track.byteCount, source: one)
            }
        }
        guard let file = item.files.first else { return [] }
        return [planned(
            (file.path as NSString).deletingPathExtension, from: file.source.url,
            bytes: file.byteCount, source: nil, single: file.audioTrack
        )]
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
    /// refused instead as it is made (`AudioExportSource.check`). With several books, each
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

    /// The point in a track that the heading names. A book of sections
    /// can begin a heading inside the audio. A plain track starts at zero.
    static func trackStart(of chapter: BookContentChapterIndex, layout: BookContentIndex.AudioLayout?) -> TimeInterval {
        layout == .segmented ? chapter.audio?.startTime ?? 0 : 0
    }

    /// The book's folder as it was offered. Record each file once, in its
    /// playback order, and resolve the chapter names against the same listing.
    static func folderSource(
        at folder: URL, listed: ListedTracks, index: BookContentIndex?, title: String, details: NamedDetails
    ) -> AudioExportSource {
        let tracks = exportedTrackNames(listed: listed, index: index).map {
            AudioExportSource.Track(path: $0.path, in: folder, name: $0.name, title: $0.title)
        }
        let places = Dictionary(tracks.enumerated().map { ($1.path, $0) }) { first, _ in first }
        var headings = (index?.chapters ?? []).compactMap { chapter -> AudioExportSource.Heading? in
            guard let place = chapter.audioFilePath.flatMap(listed.file(named:)).flatMap({ places[$0] }) else { return nil }
            let start = trackStart(of: chapter, layout: index?.audioLayout)
            return AudioExportSource.Heading(title: chapter.title, track: place, start: start)
        }
        // A section can continue into a second file without starting
        // there. That file has a title for naming it, but no marker yet.
        let marked = Set(headings.map(\.track))
        for (place, track) in tracks.enumerated() where !marked.contains(place) {
            let name = (track.path as NSString).lastPathComponent
            headings.append(AudioExportSource.Heading(title: (name as NSString).deletingPathExtension, track: place, start: 0))
        }
        return AudioExportSource(
            folder: folder, tracks: tracks, headings: headings, title: title,
            details: details,
            missingTracks: missingTracks(listed: listed, index: index)
        )
    }

    /// Only a single-file book needs a chapter read from its sound. Defer
    /// this until export, after checking it is still the offered file.
    private static func singleFileSource(
        at audio: URL, offered: AudioExportSource.Track?, title: String, access: MaintenanceFileAccess
    ) throws -> AudioExportSource {
        guard let offered else { throw AudioExportError.changedSource(audio.lastPathComponent) }
        try access.read(audio) { try offered.check(at: audio) }
        let package = audio.deletingLastPathComponent()
        let record = try savedAudioRecord(inPackage: package, access: access)
        let index = record?.contentIndex
        let starts = try index.map { try headingStarts(of: $0, audio: audio, access: access) } ?? []
        return AudioExportSource(
            folder: package,
            tracks: [offered],
            headings: zip(index?.chapters ?? [], starts).map { AudioExportSource.Heading(title: $0.title, track: 0, start: $1) },
            title: title,
            details: record?.metadata.details?.over(NamedDetails()) ?? NamedDetails()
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
    /// - Throws: as `AudioExportJob.run` and `AudioExportSource.check` do.
    static func writeConvertedAudio(
        _ audio: URL,
        book: ExportBookDetails,
        by conversion: AudioExportConversion,
        single: AudioExportSource.Track?,
        to target: URL,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation,
        environment: SpeechExportEnvironment,
        delivery: BookExportDelivery,
        progress: @escaping @Sendable (Double) -> Void
    ) throws -> BookExportChapterLoss? {
        let source = try conversion.source ?? singleFileSource(at: audio, offered: single, title: book.title, access: access)
        try source.check(access: access, cancellation: cancellation)
        var chapters: (kept: Int, total: Int)?
        try writeThroughScratchFile(to: target, cancellation: cancellation, delivery: delivery) { scratch in
            chapters = try environment.power.whileHeld(reason: AudioExportJob.powerAssertionReason) {
                try AudioExportJob.run(
                    source,
                    as: conversion.format,
                    author: book.author,
                    details: source.details,
                    to: scratch,
                    room: AudioExportJob.Room(
                        target: target.deletingLastPathComponent(), copies: delivery.copies,
                        freeSpace: environment.freeSpace, sameVolume: environment.sameVolume
                    ),
                    cancellation: cancellation,
                    progress: progress
                )
            }
            try source.check(access: access, cancellation: cancellation)
        }
        return chapters.map { BookExportChapterLoss(fileName: target.lastPathComponent, kept: $0.kept, total: $0.total) }
    }

    // MARK: Lists Beside It

    /// `entries`, the headings or bookmarks of the book, as they stand
    /// in the audio `conversion` makes from the offered tracks, exported
    /// together with their list: in files of its format, and, for tracks
    /// joined into the file named after the book, `stem`, each later by the
    /// tracks before its own.
    /// - Throws: as `AudioExportSource.check` and `AudioExportJob.starts` do.
    static func entries(
        _ entries: [ChapterListEntry],
        in conversion: AudioExportConversion,
        tracks source: AudioExportSource?,
        stem: String,
        access: MaintenanceFileAccess,
        cancellation: BookExportCancellation
    ) throws -> [ChapterListEntry] {
        guard let source, conversion.joinsTracks else {
            return entries.map {
                ChapterListEntry(title: $0.title, file: conversion.fileName(($0.file as NSString).deletingPathExtension), start: $0.start)
            }
        }
        try source.check(access: access, cancellation: cancellation)
        let starts = Dictionary(
            zip(source.tracks.map { "\(stem)/\($0.name)" }, try AudioExportJob.starts(of: source, cancellation: cancellation))
        ) { first, _ in first }
        return try entries.map { entry in
            guard let start = starts[entry.file] else { throw AudioExportError.changedSource(stem) }
            return ChapterListEntry(title: entry.title, file: conversion.fileName(stem), start: entry.start + start)
        }
    }
}
