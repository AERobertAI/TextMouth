import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers
import UniformTypeIdentifiers

// MARK: - The Plan

/// The decisions of the iPhone's copy step, which runs before the shared
/// import ever sees a file (the spec's "Adding a book", the engineering
/// review's F14): where the scratch copies go, how much room a copy needs,
/// and how a file iCloud hasn't downloaded is named. Pure functions, so the
/// Mac's tests reach every one.
enum PhoneImportCopyPlan {
    /// The folder, in the app's temporary directory, that holds every
    /// scratch copy: `tmp/PhoneImport`. Swept at launch, and once nothing
    /// imports and no question waits.
    static let scratchFolderName = "PhoneImport"

    /// The types of a RAR archive's later volumes of the older naming, ".r00" to ".s99": the picker must offer them, or
    /// they can't be chosen with their first volume (B281). Asked for by extension, since another app may declare a type
    /// of its own for them, which then goes before TextMouth's.
    static let olderVolumeTypes: [UTType] = ["r", "s"].flatMap { letter in
        (0..<100).compactMap { UTType(filenameExtension: letter + ($0 < 10 ? "0" : "") + String($0)) }
    }

    /// How many times a book's size must be free before it is copied: once
    /// for the scratch copy, once for the library's own copy the shared
    /// import makes from it.
    static let roomFactor: Int64 = 2

    /// Share the first matching book's folder with one companion of each
    /// extension. Additional copies keep their own folders and cannot overwrite
    /// each other. WebVTT preference is decided by TranscriptPairing as on Mac.
    static func folderSharing(forItemsNamed names: [String], source: (Int) -> URL? = { _ in nil }) -> [Int] {
        typealias Pair = CompanionFiles.SelectionKey
        var books: [Pair: Int] = [:]
        var companions: [Pair: [String: Int]] = [:]
        var firstTrack: [String: Int] = [:]
        var wavPacks: [Pair: Int] = [:]
        let correction = OwnAudioFormat.wavPack.companionExtension
        for (index, name) in names.enumerated() {
            let url = URL(fileURLWithPath: name, isDirectory: false)
            let ext = url.pathExtension.lowercased()
            let caption = TimedTextFormat.cueFileFormat(forExtension: ext)
            guard caption != nil || ext == correction || BookFormat.audio.fileExtensions.contains(ext) else { continue }
            // Preserve the source parent before each copy gets its own
            // UUID. Otherwise different folders' 01 files can pair.
            let pair = Pair(url, in: source(index)?.deletingLastPathComponent())
            let companion = caption != nil || ext == correction ? ext : nil
            if OwnAudioFormat.wavPack.fileExtensions.contains(ext), wavPacks[pair] == nil {
                wavPacks[pair] = index
            }
            if companion == nil, let parent = pair.parent, firstTrack[parent] == nil { firstTrack[parent] = index }
            if let companion {
                if companions[pair]?[companion] == nil { companions[pair, default: [:]][companion] = index }
            } else if books[pair] == nil {
                books[pair] = index
            }
        }
        var folders = Array(names.indices)
        for (index, book) in KindlePageFile.chosenPageFiles(forItemsNamed: names, source: source) { folders[index] = book }
        for (index, volume) in volumePlaces(forItemsNamed: names, source: source) { folders[index] = volume.first }
        for (pair, files) in companions {
            // Keep an unmatched caption beside selected audio too, under
            // its own name. The importer will explain Attach Transcript.
            let book = books[pair] ?? pair.parent.flatMap { firstTrack[$0] }
            for (ext, index) in files {
                // A correction must belong to a .wv, even if the selection
                // also holds a same-stem MP3. It never uses the caption fallback.
                if let owner = ext == correction ? wavPacks[pair] : book { folders[index] = owner }
            }
        }
        return folders
    }

    /// The later volumes among `names` that are copied beside the first volume of their archive (B281), by index: the
    /// first's index, and the name the reader looks for, which is the volume's own save for letter case (an iPhone's
    /// disk tells "Book.part2" from "book.part2"). The names are followed as the Mac's reader follows them
    /// (`RARVolumeNames.laterVolumes(among:acrossFolders:folder:)`). A volume that no first takes keeps a folder of its
    /// own, and its import says which volume is missing.
    static func volumePlaces(
        forItemsNamed names: [String], source: (Int) -> URL? = { _ in nil }
    ) -> [Int: (first: Int, name: String)] {
        RARVolumeNames.laterVolumes(among: names, acrossFolders: true) {
            source($0)?.deletingLastPathComponent().standardizedFileURL.path
        }
    }

    /// Where each of the items named `names` is copied, in one pass: the item whose scratch
    /// folder it shares (`folderSharing(forItemsNamed:)`), and the name its copy takes. A copy
    /// keeps its item's own name (a book's title comes from it), except a matching caption or page
    /// file, which takes the book's stem and a lowercase extension (FU53). The
    /// book's import looks for its page file under the book's own name, and the iPhone's disk
    /// tells case apart, so `harbour.APNX` picked with `Harbour.azw3` is copied as
    /// `Harbour.apnx`. A folder holds at most one companion per stem and extension.
    static func copyPlaces(forItemsNamed names: [String], source: (Int) -> URL? = { _ in nil }) -> [(folder: Int, name: String)] {
        let volumes = volumePlaces(forItemsNamed: names, source: source)
        return folderSharing(forItemsNamed: names, source: source).enumerated().map { index, folder in
            guard folder != index else { return (folder, names[index]) }
            if let volume = volumes[index] { return (folder, volume.name) }
            // Spelled as the book's import spells the page file beside the book's copy
            // (`CompanionFiles.file(beside:withExtension:)`), from the book's own name: a name,
            // not a path, so `isDirectory` spares a look at the disk.
            let book = URL(fileURLWithPath: names[folder], isDirectory: false)
            let ext = (names[index] as NSString).pathExtension.lowercased()
            if TimedTextFormat.cueFileFormat(forExtension: ext) != nil,
               CompanionFiles.caseFolded((names[index] as NSString).deletingPathExtension)
                != CompanionFiles.caseFolded(book.deletingPathExtension().lastPathComponent) {
                return (folder, names[index])
            }
            return (folder, book.deletingPathExtension().appendingPathExtension(ext).lastPathComponent)
        }
    }

    /// A copy's destination, shared tree and book whose companions stay together.
    typealias Place = (folder: URL, root: URL, owner: Int)

    /// Mirror only picked lists, audio and their companions below the outermost
    /// picked list's parent. Never build a destination from a playlist entry,
    /// or enumerate the source folder. Nested lists can share one track.
    static func scratchFolders(for items: [PhoneImportCopyItem], owners: [Int], in temporary: URL) -> [Place] {
        var folders = items.map { _ in scratchFolder(in: temporary, id: UUID()) }
        var groups = folders
        var roots: [[String]: URL] = [:]
        for (index, item) in items.enumerated() where !item.isFolder {
            guard let file = item.files.first?.source else { continue }
            guard M3UPlaylist.isPlaylist(file) || CueSheet.isCueSheet(file) else { continue }
            let parent = item.source.standardizedFileURL.deletingLastPathComponent().pathComponents
            if roots[parent] == nil { roots[parent] = folders[index] }
        }
        if !roots.isEmpty {
            var placed = Set<String>()
            let audio = Set(BookFormat.audio.fileExtensions)
            for (index, item) in items.enumerated() where !item.isFolder && owners[index] == index {
                guard let file = item.files.first?.source else { continue }
                guard M3UPlaylist.isPlaylist(file) || CueSheet.isCueSheet(file)
                    || audio.contains(file.pathExtension.lowercased()) else { continue }
                let parent = item.source.standardizedFileURL.deletingLastPathComponent()
                // A second selection of the same file keeps its own UUID.
                guard placed.insert(parent.appendingPathComponent(item.name, isDirectory: false).path).inserted else {
                    folders[index] = scratchFolder(in: temporary, id: UUID())
                    groups[index] = folders[index]
                    continue
                }
                var prefix: [String] = []
                var destination: URL?
                for part in parent.pathComponents {
                    if let base = destination {
                        destination = base.appendingPathComponent(part, isDirectory: true)
                    } else {
                        prefix.append(part)
                        destination = roots[prefix]
                        if let destination { groups[index] = destination }
                    }
                }
                if let destination { folders[index] = destination }
            }
        }
        return owners.map { (folders[$0], groups[$0], $0) }
    }

    /// Find sets among files that are already local, in the Inbox or
    /// after coordinated copying. A numbered .rar without ".part" stays
    /// independent unless the archive headers say otherwise.
    static func numberedSets(in files: [URL], from sources: [URL], renaming names: [URL: String] = [:]) throws -> [[URL]] {
        /// Look up a possible retry under its old name, reading the actual file.
        func name(of file: URL) -> String { names[file] ?? file.lastPathComponent }
        let candidates = files.filter {
            let part = name(of: $0)
            return !$0.hasDirectoryPath && RARVolumeNames.isFirstVolume(part)
                && !RARVolumeNames.isPartName(part) && RARVolumeNames.nextNew(after: part) != nil
        }
        guard candidates.count > 1 else { return [] }
        let byName = candidates.grouped { CompanionFiles.caseFolded(name(of: $0)) }
        let origins = Dictionary(zip(files, sources), uniquingKeysWith: { first, _ in first })
        var used = Set<URL>()
        /// Prefer the only match from the same source folder. Across
        /// folders both names have to be unique.
        func next(_ file: URL) -> URL? {
            guard let number = RARVolumeNames.nextNew(after: name(of: file)),
                  let matches = byName[CompanionFiles.caseFolded(number)], let source = origins[file] else { return nil }
            let nearby = matches.filter {
                origins[$0]?.deletingLastPathComponent() == source.deletingLastPathComponent()
            }
            let choices = nearby.isEmpty && byName[CompanionFiles.caseFolded(name(of: file))]?.count == 1 ? matches : nearby
            guard choices.count == 1, let match = choices.first, !used.contains(match) else { return nil }
            return match
        }
        var sets: [[URL]] = []
        for first in candidates where !used.contains(first) && next(first) != nil {
            let parts = try RARArchive.numberedVolumes(from: first, next: next)
            if parts.count > 1 {
                used.formUnion(parts)
                sets.append(parts)
            }
        }
        return sets
    }

    /// Only scratch copies move. The older .r00 naming keeps the first
    /// volume's title and lets the shared importer account for each part.
    static func joiningNumberedVolumes(_ copies: [URL], from sources: [URL]) throws -> [URL] {
        var moved: [URL: URL] = [:]
        for set in try numberedSets(in: copies, from: sources) {
            guard let first = set.first else { continue }
            var name = first.lastPathComponent
            for part in set.dropFirst() {
                try ImportCancellation.throwIfCancelled()
                guard let following = RARVolumeNames.nextOld(after: name) else { break }
                let target = first.deletingLastPathComponent().appendingPathComponent(following, isDirectory: false)
                do {
                    try FileManager.default.moveItem(at: part, to: target)
                } catch {
                    throw ImportFailure(fileName: part.lastPathComponent, step: .copying, underlying: error)
                }
                moved[part] = target
                name = following
            }
        }
        return copies.map { moved[$0] ?? $0 }
    }

    /// Use the same tracks for a partial selection and for the final handoff.
    static func listedFiles(at copy: URL) -> (tracks: [M3UPlaylist.Track], skipped: [M3UPlaylist.Skipped])? {
        if M3UPlaylist.isPlaylist(copy), let list = try? M3UPlaylist.read(at: copy) {
            return list.isStreaming ? ([], []) : FileImportService.distinctTracks(of: list.resolve(inFolder: copy.deletingLastPathComponent()))
        }
        guard CueSheet.isCueSheet(copy), let sheet = try? CueSheetArrangement.arranging(sheetAt: copy, measure: { _ in [:] }) else { return nil }
        return (sheet.files, sheet.skipped.flatMap(\.entries))
    }

    /// Once the last download has finished, resolve against the scratch tree
    /// just as the shared importer will. Leave malformed lists to that importer
    /// for its precise error. Only the tracks actually used lose a separate row.
    static func bookCopies(_ copies: [URL], cancellation: ImportCancellation) -> [URL] {
        // The resolver uses realpath, while the picker may omit /private.
        func key(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
        var used = Set<String>()
        for copy in copies {
            if cancellation.isCancelled { return [] }
            guard !copy.hasDirectoryPath, let list = listedFiles(at: copy) else { continue }
            for track in list.tracks { used.insert(key(track.url)) }
        }
        // Match before removing tracks, so a listed WavPack track takes
        // its correction too. A lone correction stays for its own refusal.
        // An archive's later volumes stay too: the library reads them from
        // its first, and says of each whether it did (B281).
        let books = OwnAudioConverter.droppingCorrectionsChosenWithTheirAudio(copies)
        guard !used.isEmpty else { return books }
        // Keep the caption beside its track for publishTracks, without also
        // handing it to the library as a standalone text book.
        return TranscriptPairing.droppingTranscriptsChosenWithTheirAudio(books).filter {
            !used.contains(key($0))
        }
    }

    /// `tmp/PhoneImport` in the temporary directory `temporary`.
    static func scratchRoot(in temporary: URL) -> URL {
        temporary.appendingPathComponent(scratchFolderName, isDirectory: true)
    }

    /// The scratch folder of one item: `tmp/PhoneImport/<id>`, a folder of
    /// its own, so two items with one name never meet. The copy inside keeps
    /// the item's own name, since the book's title comes from it; only a
    /// companion takes its book's name (`copyPlaces(forItemsNamed:)`).
    static func scratchFolder(in temporary: URL, id: UUID) -> URL {
        scratchRoot(in: temporary).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// The bytes that must be free to copy items of `sourceBytes` in all:
    /// `roomFactor` times as many, kept from overflowing.
    static func neededBytes(forSourceBytes sourceBytes: Int64) -> Int64 {
        let (product, overflowed) = max(sourceBytes, 0).multipliedReportingOverflow(by: roomFactor)
        return overflowed ? .max : product
    }

    /// Whether `availableBytes` free is room for items of `sourceBytes`. A
    /// volume that doesn't say how much is free is given the benefit of the
    /// doubt: the copy then fails on its own if the space runs out, and says
    /// so in the Mac's words.
    static func hasRoom(availableBytes: Int64?, sourceBytes: Int64) -> Bool {
        guard let availableBytes else { return true }
        return availableBytes >= neededBytes(forSourceBytes: sourceBytes)
    }

    /// The real name of a file iCloud lists by a placeholder, as
    /// ".Dune.epub.icloud" stands for "Dune.epub"; nil for any other name.
    /// A coordinated read of the real name downloads the file.
    static func realFileName(ofPlaceholder name: String) -> String? {
        let prefix = "."
        let suffix = ".icloud"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix), name.count > prefix.count + suffix.count else { return nil }
        let file = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        return file == "." || file == ".." ? nil : file
    }

    /// Whether `url` lies inside `folder`, comparing their standardized,
    /// symlink-resolved paths, so "/private/var/…" and "/var/…" agree. The
    /// folder itself is not inside itself.
    static func isInside(_ url: URL, folder: URL) -> Bool {
        MaintenanceFileAccess.isItem(url, inside: folder, resolvingSymlinks: true)
    }
}

// MARK: - The Stall Limit

/// Whether a download has stalled: no progress for `limit` (two minutes, as
/// the spec says), a pure value with time passed in, so tests need no clock.
/// Progress is any change in what `Marker` reads of the files being
/// downloaded, iCloud saying it is fetching one while the device is online
/// (B138: it may put a file in place only once it is whole, so a large one
/// shows no bytes for longer than the limit), or access being granted, which
/// ends the watch. A wait nothing ends is ended by Cancel Import.
struct PhoneImportStallWatch {
    /// What is read of an item's files to see whether a download moves.
    struct Marker: Equatable, Sendable {
        /// How many of the item's files are no longer only in the cloud.
        let downloadedFiles: Int
        /// The bytes the item's files take on this device so far.
        let localBytes: Int64
        /// Whether iCloud says it is fetching one of the files, with no
        /// download error, and the device has a connection.
        var isFetching = false
    }

    /// How long a download may make no progress before the copy is cancelled.
    static let limit: TimeInterval = 120
    /// The most that the time between two looks counts for. The run looks
    /// every five seconds; a longer gap is time iOS had TextMouth suspended.
    static let longestStep: TimeInterval = 20

    /// Tells this item's watch from the next one's, for a reading that comes back late.
    let id = UUID()
    /// When the watch started.
    let start: Date
    /// Whether a reading of the progress has yet to come back.
    var isReading = false
    /// The last marker read, nil before the first.
    private(set) var lastMarker: Marker?
    /// When progress was last seen: the watch's start, or the last change.
    private(set) var lastProgress: Date
    /// When the files last changed, or the listener last heard of the wait.
    private var lastSign: Date
    /// When the run last looked.
    private var lastLook: Date

    /// A watch that starts counting at `start`.
    init(startingAt start: Date) {
        self.start = start
        lastProgress = start
        lastSign = start
        lastLook = start
    }

    /// Takes a look at `date`. The time TextMouth stood still since the last
    /// one is no stall: a listener who locked the phone would come back to a
    /// download given up while it went on.
    mutating func look(at date: Date) {
        lastProgress += max(0, date.timeIntervalSince(lastLook) - Self.longestStep)
        lastLook = date
    }

    /// Takes `marker`, read at `date`: a change of the files since the last is
    /// progress, as is a file being fetched, and restarts the count. The first
    /// marker is otherwise the baseline.
    mutating func note(_ marker: Marker, at date: Date) {
        let changed = lastMarker.map { $0.downloadedFiles != marker.downloadedFiles || $0.localBytes != marker.localBytes } ?? false
        if changed { lastSign = date }
        if changed || marker.isFetching { lastProgress = date }
        lastMarker = marker
    }

    /// Whether the listener is to hear, at `date`, that the wait goes on:
    /// true once for each `limit` in which iCloud says it is fetching and
    /// the files show nothing of it, so that nobody waits in silence.
    mutating func takesReminder(at date: Date) -> Bool {
        guard lastMarker?.isFetching == true, date.timeIntervalSince(lastSign) >= Self.limit else { return false }
        lastSign = date
        return true
    }

    /// Whether no progress has been seen for `limit` by `date`.
    func hasStalled(at date: Date) -> Bool {
        date.timeIntervalSince(lastProgress) >= Self.limit
    }
}

// MARK: - One Item

/// One item a person chose or another app sent, planned for its copy: a file,
/// or a folder (a DAISY book's folder, a folder of tracks, or a TextMouth
/// package), whose files are coordinated one by one, since a coordinated read
/// of a folder doesn't bring down its children.
struct PhoneImportCopyItem: Equatable, Sendable {
    /// One file to copy.
    struct File: Equatable, Sendable {
        /// Where it is read from: for a placeholder iCloud lists, the real
        /// name's URL, whose coordinated read downloads it.
        let source: URL
        /// Its path inside the item, "Dune.epub" for a file item, and
        /// "Disc 1/01.mp3" for a track in a folder.
        let relativePath: String
    }

    /// The URL chosen or sent, which the scope is started on.
    let source: URL
    /// Its name, which its copy keeps.
    let name: String
    /// Whether it is a folder, whose copy is a folder of the same name.
    let isFolder: Bool
    /// Its files, in a stable order.
    let files: [File]
    /// Their size in all, as far as their metadata tells.
    let byteCount: Int64
    /// Whether any file is only in the cloud, so the copy downloads it first,
    /// and the card says "Downloading".
    let needsDownload: Bool

    /// The item at `url`, planned by listing it. Reads metadata only: no
    /// file's content is read, and nothing is downloaded.
    /// - Throws: the file system's error when `url` can't be read at all, or
    ///   a folder in it can't be listed, which that error names.
    static func plan(for url: URL) throws -> PhoneImportCopyItem {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        let values = try url.resourceValues(forKeys: keys)
        let name = url.lastPathComponent
        guard values.isDirectory == true else { return file(at: url, size: values.fileSize ?? 0, download: isOnlyInCloud(url)) }
        var files: [File] = []
        var bytes: Int64 = 0
        var needsDownload = false
        var unlisted: Error?
        let base = url.resolvingSymlinksInPath().path
        // Hidden files are listed too: iCloud may list a file not yet
        // downloaded as a hidden placeholder, which stands for a real file.
        guard let walk = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { folder, error in
                // Passed over, a folder that can't be listed now, such as one in the cloud that times out (TN3150), would
                // be missing from the book without a word. A hidden one, such as a USB stick's trash, belongs to no book
                // but a TextMouth package.
                let inside = folder.resolvingSymlinksInPath().path.dropFirst(base.count)
                let isPassedOver = inside.contains("/.") && !FileImportService.isBookPackage(url)
                if !isPassedOver { unlisted = error }
                return isPassedOver
            }
        ) else { throw CocoaError(.fileReadUnknown) }
        while let child = walk.nextObject() as? URL {
            let childValues = try? child.resourceValues(forKeys: keys)
            guard childValues?.isDirectory != true else { continue }
            let realChild = realURL(of: child)
            // Its place is where the walk met it. Resolving its path instead would move a link to the place it leads
            // to, and a file not downloaded yet to the folder's top: Foundation takes "/private" off the paths of
            // existing files only.
            let relative = realChild.pathComponents.suffix(walk.level).joined(separator: "/")
            files.append(File(source: realChild, relativePath: relative))
            bytes += Int64(childValues?.fileSize ?? 0)
            needsDownload = needsDownload || isOnlyInCloud(child)
        }
        if let unlisted { throw unlisted }
        files.sortStably { $0.relativePath < $1.relativePath }
        return PhoneImportCopyItem(source: url, name: name, isFolder: true, files: files, byteCount: bytes, needsDownload: needsDownload)
    }

    /// Even an unreadable choice still has a name and a place among its companions.
    static func file(at url: URL, size: Int = 0, download: Bool = false) -> Self {
        let real = realURL(of: url)
        return Self(source: url, name: real.lastPathComponent, isFolder: false,
                    files: [File(source: real, relativePath: real.lastPathComponent)], byteCount: Int64(size), needsDownload: download)
    }

    /// The URL a coordinated read must name for the file at `url`: its real
    /// name's, when `url` is an iCloud placeholder; `url` itself otherwise.
    private static func realURL(of url: URL) -> URL {
        guard let real = PhoneImportCopyPlan.realFileName(ofPlaceholder: url.lastPathComponent) else { return url }
        return url.deletingLastPathComponent().appendingPathComponent(real)
    }

    /// Whether the file at `url` is only in the cloud: an iCloud placeholder,
    /// a dataless file, or an item whose downloading status isn't current.
    private static func isOnlyInCloud(_ url: URL) -> Bool {
        if PhoneImportCopyPlan.realFileName(ofPlaceholder: url.lastPathComponent) != nil { return true }
        if DatalessFiles.isDataless(url) { return true }
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus else { return false }
        return status != .current
    }

    /// What the stall watch reads of this item's files now: `cloud` says
    /// whether one is being fetched, which counts only while `isOnline`.
    func marker(cloud: UbiquitousItemStatusProvider = UbiquitousItemStatusProvider(), isOnline: Bool = true) -> PhoneImportStallWatch.Marker {
        var downloaded = 0
        var localBytes: Int64 = 0
        var fetching = false
        for file in files {
            if !DatalessFiles.isDataless(file.source), FileManager.default.fileExists(atPath: file.source.path) {
                downloaded += 1
            }
            localBytes += SyncFolderIO.allocatedBytes(of: file.source) ?? 0
            // One file being fetched is enough, so ask no further.
            if isOnline, !fetching {
                let status = cloud.status(of: file.source)
                fetching = status.state == .downloading && status.downloadError == nil
            }
        }
        return PhoneImportStallWatch.Marker(downloadedFiles: downloaded, localBytes: localBytes, isFetching: fetching)
    }

    /// Copies this item's files, read at `grantedURLs` (each file's URL as
    /// its coordinated read granted it, in `files`' order), into `folder`,
    /// keeping their names and the folder's shape, or naming a file item's
    /// copy `copyName` (`PhoneImportCopyPlan.copyPlaces(forItemsNamed:)`). Stops between files once
    /// `cancellation` is cancelled.
    /// - Returns: The copy of the item: the file, or the folder.
    /// - Throws: `ImportCancelled` once cancelled; the file system's error
    ///   for a file that can't be copied.
    func copy(readingFrom grantedURLs: [URL], into folder: URL, named copyName: String? = nil, cancellation: ImportCancellation) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let itemCopy = folder.appendingPathComponent(isFolder ? name : (copyName ?? name), isDirectory: isFolder)
        if isFolder {
            try manager.createDirectory(at: itemCopy, withIntermediateDirectories: true)
        }
        for (index, file) in files.enumerated() {
            guard !cancellation.isCancelled else { throw ImportCancelled() }
            let readURL = index < grantedURLs.count ? grantedURLs[index] : file.source
            // Never put a link in a scratch tree where a later track or
            // playlist could follow it out of the chosen files.
            if !isFolder, try readURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                throw CocoaError(.fileReadNoPermission)
            }
            let destination = isFolder ? itemCopy.appendingPathComponent(file.relativePath) : itemCopy
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: readURL, to: destination)
        }
        return itemCopy
    }
}

// MARK: - One Run

/// One coordinated copy of the items a person chose or another app sent,
/// into scratch folders of the app's own, before the shared import is handed
/// the copies (the spec's "Adding a book", the engineering review's F14).
///
/// Nothing reads a chosen file plainly: each file is read under
/// `NSFileCoordinator`, which downloads a file that's only in iCloud first
/// ("the coordinated read operation blocks until the file finishes
/// downloading (or fails to download)", Apple's iCloud design guide). The
/// asynchronous form, `coordinate(with:queue:byAccessor:)`, keeps the wait
/// off every queue, so `cancel()` (Cancel Import) and the stall limit can end
/// it from the main thread: the header says `cancel()` "can be invoked from
/// any thread" and a waiting call then "will stop waiting and return
/// immediately" with `NSUserCancelledError`.
///
/// The run works on a queue of its own, never the import queue, so a file
/// provider that hangs never holds up an import. It starts each item's
/// security scope, checks there is room for twice the items' size, copies,
/// stops the scopes, and says how it ended once, on the main thread.
@MainActor
final class PhoneImportCopyRun {
    /// How a run ended.
    enum Outcome: Equatable, Sendable {
        /// The library receives the complete books in selection order.
        case copied([URL])
        /// There wasn't room for twice the items' size.
        case noRoom
        /// The item named `name` made no download progress for the stall
        /// limit, and its copy was cancelled.
        case stalled(name: String)
        /// `cancel()` was called.
        case cancelled
        /// The item named `name` couldn't be read or copied, for
        /// `description`, the system's sentence.
        case failed(name: String, description: String)

        /// The single-file wording also serves each line of a batch alert.
        var reason: String? {
            switch self {
            case .stalled(let name): return PhoneImportWording.downloadFailed(name)
            case .failed(let name, let description):
                let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                                    userInfo: [NSLocalizedDescriptionKey: description])
                return ImportFailure(fileName: name, step: .readingSource, underlying: error).errorDescription
            case .noRoom, .copied, .cancelled: return nil
            }
        }
    }

    /// What the run is doing, for the progress card.
    struct Status: Equatable, Sendable {
        /// The item being copied, by its display name ("Dune").
        let name: String
        /// Whether it is coming down from the cloud.
        let isDownloading: Bool
    }

    /// The URLs to copy, in order.
    let sources: [URL]
    /// Where the scratch folders go: the app's temporary directory.
    private let temporaryDirectory: URL
    /// How many bytes are free where the scratch folders go, nil when the
    /// volume doesn't say: `volumeAvailableCapacityForImportantUsage`, unless
    /// a test passes its own.
    private let availableBytes: @Sendable (URL) -> Int64?
    /// Tells the time, for the stall limit.
    private let now: @MainActor () -> Date
    /// How often a download's progress is read.
    private let stallCheckInterval: TimeInterval
    /// Says whether iCloud is fetching a file.
    private let cloud: UbiquitousItemStatusProvider
    /// Says whether the device has a connection to fetch over.
    private let reachability: NetworkReachability
    /// Told on the main thread, with the seconds waited, each time the
    /// listener is to hear that a download goes on.
    private let stillDownloading: @MainActor (TimeInterval) -> Void
    /// Told on the main thread each time the item under way changes.
    private let statusChanged: @MainActor (Status?) -> Void

    /// The run's own serial queue, which plans, starts and stops the scopes,
    /// and copies; never the import queue.
    private let workQueue = DispatchQueue(label: "com.textmouth.phone-import-copy", qos: .userInitiated)
    /// The queue the coordinator calls each accessor on, over `workQueue`.
    private let accessQueue: OperationQueue
    /// Where a download's progress is read. Not `workQueue`: a file provider
    /// that hangs in the reading would hold up the coordinator's answer there,
    /// and Cancel Import with it.
    private let progressQueue = DispatchQueue(label: "com.textmouth.phone-import-copy.progress", qos: .utility)
    /// Only Cancel Import ends the entire selection.
    private let cancellation = ImportCancellation()
    /// The coordinator of the item waiting for access, nil between items.
    private var coordinator: NSFileCoordinator?
    /// The stall limit's timer while an item waits for access.
    private var stallTimer: Timer?
    /// The watch of the item waiting for access.
    private var stallWatch: PhoneImportStallWatch?
    /// Why the current wait stopped. A stall lasts only until its coordinator answers.
    private var endingReason: Outcome?
    /// Index by selection, since even identical names or URLs can occur twice.
    private var failures: [Int: Outcome] = [:]
    private var staged: [Int: URL] = [:]
    /// Successful copies and their originals stay paired through volume renaming and Inbox settlement.
    private(set) var copies: [URL] = []
    private(set) var copiedSources: [URL] = []
    /// Failures and companions of incomplete books, in the order chosen.
    private(set) var leftOut: [(source: URL, reason: String)] = []
    /// The items, once planned.
    private var items: [PhoneImportCopyItem] = []
    /// The scratch folder of each item, once planned (`PhoneImportCopyPlan.copyPlaces(forItemsNamed:)`).
    private var folders: [PhoneImportCopyPlan.Place] = []
    /// The name each item's copy is given, once planned (`PhoneImportCopyPlan.copyPlaces(forItemsNamed:)`).
    private var copyNames: [String] = []
    /// The scopes started, to stop at the end.
    private var scopedURLs: [URL] = []
    /// Called once, as the run ends.
    private var completion: (@MainActor (Outcome) -> Void)?

    /// A run over `sources`. The defaults are the app's: the system's
    /// temporary directory and free space, the clock, a check every five
    /// seconds, iCloud's own word on each file, and the network's.
    init(
        sources: [URL],
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        availableBytes: @escaping @Sendable (URL) -> Int64? = PhoneImportCopyRun.systemAvailableBytes(at:),
        now: @escaping @MainActor () -> Date = { Date() },
        stallCheckInterval: TimeInterval = 5,
        cloud: UbiquitousItemStatusProvider = UbiquitousItemStatusProvider(),
        reachability: NetworkReachability = .system,
        stillDownloading: @escaping @MainActor (TimeInterval) -> Void = { _ in },
        statusChanged: @escaping @MainActor (Status?) -> Void = { _ in }
    ) {
        self.sources = sources
        self.temporaryDirectory = temporaryDirectory
        self.availableBytes = availableBytes
        self.now = now
        self.stallCheckInterval = stallCheckInterval
        self.cloud = cloud
        self.reachability = reachability
        self.stillDownloading = stillDownloading
        self.statusChanged = statusChanged
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.underlyingQueue = workQueue
        queue.name = "com.textmouth.phone-import-copy.access"
        accessQueue = queue
    }

    /// The bytes free for important use on the volume of `url`, which is what
    /// Apple's documentation says to check before a copy a person asked for.
    nonisolated static func systemAvailableBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Starts the run; `completion` hears how it ended, once, on the main
    /// thread. Only scratch copies get the restored volume names.
    /// A second call does nothing.
    func start(volumeNames: [URL: String] = [:], completion: @escaping @MainActor (Outcome) -> Void) {
        guard self.completion == nil else { return }
        self.completion = completion
        let sources = sources
        let temporary = temporaryDirectory
        let availableBytes = availableBytes
        workQueue.async { [weak self] in
            // Read once, so the closures below capture a constant. A run cancelled and let go by now starts no scope,
            // which nothing would stop.
            guard let run = self else { return }
            // The scopes start first: listing a security-scoped folder needs it.
            let scoped = sources.filter { $0.startAccessingSecurityScopedResource() }
            var planned: [PhoneImportCopyItem] = []
            var unlisted: [Int: Outcome] = [:]
            for (index, source) in sources.enumerated() {
                do {
                    planned.append(try PhoneImportCopyItem.plan(for: source))
                } catch {
                    let item = PhoneImportCopyItem.file(at: source)
                    planned.append(item)
                    unlisted[index] = .failed(name: item.name, description: error.localizedDescription)
                }
            }
            let total = planned.reduce(Int64(0)) { $0.clampedPlus($1.byteCount) }
            let room = PhoneImportCopyPlan.hasRoom(availableBytes: availableBytes(temporary), sourceBytes: total)
            // Constants, for the closure that crosses to the main thread.
            let plan = planned
            let failures = unlisted
            let names = plan.map { volumeNames[$0.source] ?? $0.name }
            let places = PhoneImportCopyPlan.copyPlaces(forItemsNamed: names) { plan[$0].source }
            let folders = PhoneImportCopyPlan.scratchFolders(for: plan, owners: places.map(\.folder), in: temporary)
            DispatchQueue.main.async {
                run.scopedURLs = scoped
                run.items = plan
                run.failures = failures
                run.folders = folders
                run.copyNames = places.map(\.name)
                if room { run.copyItem(at: 0) } else { run.finish(.noRoom) }
            }
        }
    }

    /// Cancels the run: an item waiting for access stops waiting, and a copy
    /// under way stops before its next file. Its scratch copies are left for
    /// the sweep. Does nothing once the run has ended.
    func cancel() {
        end(early: .cancelled)
    }

    // MARK: Steps

    /// Copy the next readable choice. Skip any run of listing failures
    /// iteratively, even for thousands of missing files.
    private func copyItem(at start: Int) {
        var index = start
        while index < items.count, failures[index] != nil { index += 1 }
        guard index == items.count, !failures.isEmpty else { return coordinate(at: index) }
        // Resolve each list separately. Independent books can share a scratch tree.
        let items = items, staged = staged, folders = folders, cancellation = cancellation
        workQueue.async {
            var omit = Set<Int>()
            for group in items.indices.grouped(by: { folders[$0].root }).values where group.count > 1 && group.contains(where: { staged[$0] == nil }) {
                if cancellation.isCancelled { break }
                let failed = Set(group.filter { staged[$0] == nil }.map { folders[$0].owner })
                var held = failed, needed = Set<Int>()
                let positions = Dictionary(group.compactMap { place in
                    staged[place].map { ($0.resolvingSymlinksInPath().path, place) }
                }, uniquingKeysWith: min)
                for place in group {
                    if cancellation.isCancelled { break }
                    guard let file = items[place].files.first?.source, !items[place].isFolder,
                          M3UPlaylist.isPlaylist(file) || CueSheet.isCueSheet(file) else { continue }
                    // An unreadable list may claim any unassigned track.
                    guard let url = staged[place], let list = PhoneImportCopyPlan.listedFiles(at: url) else {
                        held.formUnion(group)
                        continue
                    }
                    let members = list.tracks.compactMap { positions[$0.url.path] }
                    if (try? PhoneImportRefusal.requireTracks(list.skipped)) == nil
                        || members.count != list.tracks.count || !failed.isDisjoint(with: members) {
                        held.insert(place)
                        held.formUnion(members)
                    } else {
                        needed.insert(place)
                        needed.formUnion(members)
                    }
                }
                held.subtract(needed)
                omit.formUnion(group.filter { held.contains(folders[$0].owner) })
            }
            DispatchQueue.main.async { [omit] in self.coordinate(at: items.count, omitting: omit) }
        }
    }

    /// Coordinate one item, or resolve the complete books after the final copy.
    private func coordinate(at index: Int, omitting incomplete: Set<Int> = []) {
        guard !cancellation.isCancelled else { return finish(.cancelled) }
        guard index < items.count else {
            for (place, item) in items.enumerated() {
                if let copy = staged[place], !incomplete.contains(place) {
                    copies.append(copy)
                    copiedSources.append(item.source)
                } else {
                    leftOut.append((item.source, failures[place]?.reason ?? ImportProgressWording.failed(item.name)))
                }
            }
            if copies.isEmpty, let failure = items.indices.firstResult({ failures[$0] }) { return finish(failure) }
            // Reading the lists belongs off the main thread. Keep this run
            // active until resolution finishes, including across Cancel.
            let copies = copies
            let sources = copiedSources
            let cancellation = cancellation
            workQueue.async { [self] in
                do {
                    let placed = try ImportCancellation.$current.withValue(cancellation) {
                        try PhoneImportCopyPlan.joiningNumberedVolumes(copies, from: sources)
                    }
                    let books = PhoneImportCopyPlan.bookCopies(placed, cancellation: cancellation)
                    DispatchQueue.main.async {
                        self.copies = placed
                        self.finish(self.endingReason ?? .copied(books))
                    }
                } catch is ImportCancelled {
                    DispatchQueue.main.async { self.finish(self.endingReason ?? .cancelled) }
                } catch {
                    let copy = error as? ImportFailure
                    let failure = Outcome.failed(name: copy?.fileName ?? "", description: (copy?.underlying ?? error).localizedDescription)
                    DispatchQueue.main.async { self.finish(self.endingReason ?? failure) }
                }
            }
            return
        }
        let item = items[index]
        statusChanged(Status(name: ImportProgressWording.displayName(ofFileNamed: item.name), isDownloading: item.needsDownload))
        guard !cancellation.isCancelled else { return finish(.cancelled) }
        let intents = item.files.map { NSFileAccessIntent.readingIntent(with: $0.source, options: []) }
        let folder = folders[index].folder
        let copyName = index < copyNames.count ? copyNames[index] : item.name
        let coordinator = NSFileCoordinator(filePresenter: nil)
        self.coordinator = coordinator
        startStallWatch(for: item)
        let cancellation = cancellation
        coordinator.coordinate(with: intents, queue: accessQueue) { [weak self] error in
            // On the access queue: the files can be read only inside here.
            let run = self
            let result: Result<URL, Error>
            if let error {
                result = .failure(error)
            } else {
                // Access is granted: the download, if any, is done.
                DispatchQueue.main.async { run?.stopStallWatch() }
                do {
                    result = .success(try item.copy(readingFrom: intents.map(\.url), into: folder, named: copyName, cancellation: cancellation))
                } catch {
                    result = .failure(error)
                }
            }
            DispatchQueue.main.async {
                run?.copiedItem(at: index, result: result)
            }
        }
    }

    /// A late grant can beat the stall cancellation. Accept a complete
    /// copy in that case. An explicit Cancel always wins over either result.
    private func copiedItem(at index: Int, result: Result<URL, Error>) {
        stopStallWatch()
        coordinator = nil
        guard !cancellation.isCancelled else { return finish(.cancelled) }
        switch result {
        case .success(let copy):
            staged[index] = copy
        case .failure(let error):
            if let endingReason {
                failures[index] = endingReason
            } else if error is ImportCancelled || Self.isCancellation(error) {
                return finish(.cancelled)
            } else {
                failures[index] = .failed(name: items[index].name, description: error.localizedDescription)
            }
        }
        endingReason = nil
        copyItem(at: index + 1)
    }

    /// Whether `error` is the coordinator's word for a cancelled wait.
    private static func isCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError
    }

    /// Cancel stops the entire copy even if a stall stopped this coordinator first.
    private func end(early reason: Outcome) {
        guard completion != nil, !cancellation.isCancelled else { return }
        endingReason = reason
        if reason == .cancelled { cancellation.cancel() }
        stopStallWatch()
        coordinator?.cancel()
        // Still planning: a file provider that never lists the chosen folder can't hold up Cancel Import (FU39).
        if items.isEmpty { finish(reason) }
    }

    /// Ends the run with `outcome`, once: the scopes stop on the work queue,
    /// the card hears nothing is under way, and `completion` is told.
    private func finish(_ outcome: Outcome) {
        // Before the guard: the scopes of a run cancelled while it was planned come with the plan, after its end.
        let scoped = scopedURLs
        scopedURLs = []
        workQueue.async {
            for url in scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let completion else { return }
        self.completion = nil
        stopStallWatch()
        coordinator = nil
        statusChanged(nil)
        completion(outcome)
    }

    // MARK: The Stall Limit

    /// Starts reading `item`'s download progress every `stallCheckInterval`,
    /// for an item that needs downloading; one already here never stalls.
    private func startStallWatch(for item: PhoneImportCopyItem) {
        stopStallWatch()
        guard item.needsDownload else { return }
        stallWatch = PhoneImportStallWatch(startingAt: now())
        let timer = Timer(timeInterval: stallCheckInterval, repeats: true) { [weak self] _ in
            // A timer on the main run loop fires on the main thread.
            MainActor.assumeIsolated { self?.checkStall(of: item) }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallTimer = timer
    }

    /// Reads `item`'s progress off the main thread, then judges it on it.
    /// While the last reading hasn't come back, the time alone is judged, so
    /// a file provider that hangs ends the wait too.
    private func checkStall(of item: PhoneImportCopyItem) {
        guard let watch = stallWatch else { return }
        guard !watch.isReading else {
            judgeStall(nil, of: item)
            return
        }
        stallWatch?.isReading = true
        let id = watch.id
        let cloud = cloud
        let reachability = reachability
        progressQueue.async { [weak self] in
            let run = self
            let marker = item.marker(cloud: cloud, isOnline: reachability.isOnline())
            DispatchQueue.main.async {
                guard let run, run.stallWatch?.id == id else { return }
                run.stallWatch?.isReading = false
                run.judgeStall(marker, of: item)
            }
        }
    }

    /// Notes `marker`, if one was read, and skips `item` once it has made
    /// no progress for the stall limit, or tells that the wait goes on.
    private func judgeStall(_ marker: PhoneImportStallWatch.Marker?, of item: PhoneImportCopyItem) {
        guard var watch = stallWatch else { return }
        let date = now()
        watch.look(at: date)
        if let marker { watch.note(marker, at: date) }
        let reminds = watch.takesReminder(at: date)
        stallWatch = watch
        if watch.hasStalled(at: date) {
            end(early: .stalled(name: ImportProgressWording.displayName(ofFileNamed: item.name)))
        } else if reminds {
            stillDownloading(date.timeIntervalSince(watch.start))
        }
    }

    /// Stops the stall limit's timer.
    private func stopStallWatch() {
        stallTimer?.invalidate()
        stallTimer = nil
        stallWatch = nil
    }
}
