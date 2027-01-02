import AVFoundation
import CryptoKit
import os
import TextMouthBase
import TextMouthParsers

/// Where a book's package keeps its audio edit history (FR04), and the files
/// that history needs besides the book's own audio:
///
///     <Title>-<Author>-<date>-<ID>.tmb/
///         <Title>.m4b                       the book's audio, as last rendered
///         original-take.caf                 a recording's original, while the policy keeps it
///         audioEdits/
///             edits.json                    the edit lists (`AudioEditHistory`)
///             places.json                   routes between saved recordings
///             originals/<Title>.m4b         an imported file's original, while the policy keeps it
///             originals/audio/Disc 2/03.mp3 the original of one track of a book of several
///             takes/<ID>.caf                the replacement audio of punch-ins
///             edits.json.set-aside-…        a history as it was when edits in it were started over
///             takes-set-aside/<ID>.caf      the takes such edits used (`AudioEditSetAside`)
///
/// Everything lives in one folder at the package root, so the code that
/// looks for a package's own content (`FileImportService.isPackageContentName`)
/// and a book of several tracks, whose tracks are found by looking through
/// its audio folder, both pass over it by its one name. A recording's take
/// stays where the Record window put it.
///
/// Every path a history records is relative to the package, and is used
/// only when it stays inside it (`url(of:in:)`), however edits.json was
/// edited. A link in the place of the folder, or of anything above in it, is
/// not followed either (`holdsLink(in:)`).
enum AudioEditPackage {
    /// The folder at the package root holding the audio edit history
    /// (`PackageFileNames.audioEditsFolderName`).
    static let folderName = PackageFileNames.audioEditsFolderName
    /// The history's file name inside that folder.
    static let historyFileName = "edits.json"
    /// The history as a package-relative path in a sync manifest.
    static let historyPath = folderName + "/" + historyFileName
    /// The folder, inside `folderName`, of imported files' originals.
    static let originalsFolderName = "originals"
    /// The folder, inside `folderName`, of punch-in takes
    /// (`PackageFileNames.audioEditTakesFolderName`).
    static let takesFolderName = PackageFileNames.audioEditTakesFolderName

    /// The file, inside `folderName`, of the routes between saved recordings.
    private static let routesFileName = "places.json"
    /// The folder, inside `folderName`, of takes a new history doesn't use.
    private static let setAsideTakesFolderName = "takes-set-aside"
    /// Separates the history's name from the time in the name of a copy that `keepSetAside` made.
    private static let setAsideMarker = ".set-aside-"
    /// A new copy says which list in its unchanged history was set aside.
    private static let trackMarker = setAsideMarker + "track-"
    private static let dateMarker = ".at-"

    /// The history's folder in the package at `package`.
    static func folder(in package: URL) -> URL {
        package.appendingPathComponent(folderName, isDirectory: true)
    }

    /// The history's file in the package at `package`.
    static func historyURL(in package: URL) -> URL {
        folder(in: package).appendingPathComponent(historyFileName)
    }

    /// Older editors rewrite edits.json without members they don't know.
    /// A separate package file survives that rewrite and travels with the sound.
    static func routesURL(in package: URL) -> URL {
        folder(in: package).appendingPathComponent(routesFileName)
    }

    /// The takes' folder, as a path inside the package.
    static var takesFolder: String {
        "\(folderName)/\(takesFolderName)"
    }

    /// The folder of takes set aside, as a path inside the package.
    static var setAsideTakesFolder: String {
        "\(folderName)/\(setAsideTakesFolderName)"
    }

    /// Where the copy of `take` stands once it is set aside. Both are paths inside the package, and the file's name is the
    /// same. A name alone cannot vouch for its contents after a failed sync or a restore.
    static func setAsideCopy(ofTake take: String) -> String {
        "\(setAsideTakesFolder)/\((take as NSString).lastPathComponent)"
    }

    /// A take is one visible file directly in takes. Never let a path in
    /// edits.json turn Put Back into a write elsewhere in the package.
    static func isTake(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return !name.hasPrefix(".") && !name.contains("\0") && BookOrigin.isPlainFileName(name) && path == "\(takesFolder)/\(name)"
    }

    /// Where the original of `audioFile`, a path inside the package, is kept
    /// once an imported book's file is first edited: under the originals
    /// folder at the same path, so it keeps the file's own name and
    /// extension, which AVFoundation reads it by.
    static func originalFile(forAudioFile audioFile: String) -> String {
        "\(folderName)/\(originalsFolderName)/\(audioFile)"
    }

    /// A hand-edited history cannot turn another file, such as the book
    /// or an inserted sound, into an original due for deletion.
    static func isOriginal(_ path: String) -> Bool {
        path == BookOrigin.originalTakeFileName || (path.hasPrefix("\(folderName)/\(originalsFolderName)/") && isInsidePackage(path))
    }

    /// Files whose removal by sync must wait for the edit histories.
    static func isEditSound(_ path: String) -> Bool {
        path.hasPrefix(takesFolder + "/") || path.hasPrefix(setAsideTakesFolder + "/") || isOriginal(path)
    }

    // MARK: Paths Inside the Package

    /// Whether `path` names a place inside a package: relative, not empty,
    /// and without an empty, ".", or ".." component that could make it reach
    /// elsewhere.
    static func isInsidePackage(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// Whether a link stands in the place of the history's folder in the
    /// package at `package`, or of a file or folder TextMouth keeps in it
    /// (FU134). An import refuses links, so another program or a hand put it
    /// there. What it leads to may be another book's: its edits would pass for
    /// this book's, and a change would write there and delete its takes.
    static func holdsLink(in package: URL) -> Bool {
        let folder = folder(in: package)
        let kept = [historyFileName, routesFileName, originalsFolderName, takesFolderName, setAsideTakesFolderName]
        return ([package, folder] + kept.map { folder.appendingPathComponent($0) }).contains(where: FileImportService.isSymbolicLink)
    }

    /// The URL of `path` inside the package at `package`, or nil when the path
    /// could reach outside it (`isInsidePackage(_:)`).
    static func url(of path: String, in package: URL) -> URL? {
        guard isInsidePackage(path) else { return nil }
        return package.appendingPathComponent(path)
    }

    /// The path of `file` inside the package at `package`, or nil when the
    /// file is not inside it. Both are compared with links resolved, as
    /// Foundation may spell a folder under /var as /private/var.
    static func path(of file: URL, in package: URL) -> String? {
        let base = package.resolvingSymlinksInPath().standardizedFileURL.path
        let full = file.resolvingSymlinksInPath().standardizedFileURL.path
        guard full.hasPrefix(base + "/") else { return nil }
        let relative = String(full.dropFirst(base.count + 1))
        return isInsidePackage(relative) ? relative : nil
    }

    /// The SHA-256 of the audio file at `path` inside the package at
    /// `package`, by which an edit list knows it (`AudioEditedFile.checksum`);
    /// nil when there is no such file, or it can't be read here: one only in
    /// the cloud is left there.
    static func checksum(of path: String, in package: URL) -> String? {
        guard let file = url(of: path, in: package) else { return nil }
        return try? DatalessFiles.withoutDownloading { try FileDigest.sha256(of: file) }
    }

    /// The checksums `knownChecksum(of:in:)` has read since TextMouth started,
    /// by the files' paths, each with the stamp of the file it is of.
    private static let known = OSAllocatedUnfairLock<[String: (stamp: OriginalFileStamp, checksum: String)]>(initialState: [:])

    /// Ten hours of uncompressed audio take seconds to read. Reuse a
    /// checksum only for the same file with no change even to its status.
    /// A replacement can have the very same size and modification time.
    static func knownChecksum(of path: String, in package: URL) -> String? {
        guard let file = url(of: path, in: package) else { return nil }
        guard let stamp = OriginalFileStamp(of: file) else { return nil }
        if let last = known.withLock({ $0[file.path] }), last.stamp.stillHoldsArchive(stamp) { return last.checksum }
        guard let checksum = checksum(of: path, in: package) else { return nil }
        // Kept only when the file stayed the same while it was read.
        guard let now = OriginalFileStamp(of: file), stamp.stillHoldsArchive(now) else { return nil }
        known.withLock { $0[file.path] = (stamp, checksum) }
        return checksum
    }

    // MARK: Setting Edits Aside

    /// The track position only has meaning for these exact bytes. A
    /// second device writing a different history gets a different name.
    static func marker(for bytes: Data, track: Int) -> String {
        trackMarker + "\(track)-" + SHA256.hash(data: bytes).lowercaseHex + dateMarker
    }

    /// Keeps what starting `list` over would lose (B208), before the list is
    /// taken out of the history of the package at `package`: a copy of
    /// edits.json beside it, and of each take its edits recorded, which no
    /// list uses afterwards and the store would delete. Returns
    /// the history copy's name.
    /// - Throws: when either copy can't be made. The current edits stay.
    static func keepSetAside(_ list: AudioEditList, inPackage package: URL) throws -> String {
        let history = historyURL(in: package)
        let bytes = try SavedFile.readWithoutDownloading(history)
        guard let index = AudioEditHistoryStore.history(in: bytes)?.index(of: list.audioFile) else {
            throw AudioEditError.fileChanged
        }
        // Check the history copy after the potentially long sound copies.
        try keepTakes(list.takesNamed, inPackage: package)
        return try preserve(history, bytes: bytes, marker: marker(for: bytes, track: index)).lastPathComponent
    }

    /// Makes sure that a copy of the history of the package at `package`,
    /// which can't be used, stands beside it before it is replaced. The read
    /// that found it damaged made one, unless the disk was full then.
    /// - Throws: when no copy can be made.
    static func keepUnusableHistory(inPackage package: URL) throws {
        let history = historyURL(in: package)
        _ = try preserve(history, bytes: try? SavedFile.readWithoutDownloading(history), marker: LibraryIndexQuarantine.nameMarker)
    }

    /// A previous copy may itself be a link or only in the cloud. For
    /// unreadable bytes the only verifiable backup is a hard link to
    /// the actual file, which survives the atomic replacement of edits.json.
    private static func preserve(_ file: URL, bytes: Data?, marker: String) throws -> URL {
        try DatalessFiles.withoutDownloading {
            guard try hasLocalFile(at: file), let original = FileIdentity(itemAt: file),
                  let copy = SavedFile.preserveUnusable(file, bytes: bytes, marker: marker),
                  try hasLocalFile(at: copy), let saved = FileIdentity(itemAt: copy) else { throw CocoaError(.fileWriteUnknown) }
            if let bytes {
                guard saved != original, try SavedFile.readWithoutDownloading(copy) == bytes else { throw CocoaError(.fileWriteUnknown) }
                try SavedFile.flushAllToDisk(at: copy)
            } else if saved != original {
                throw CocoaError(.fileWriteUnknown)
            }
            return copy
        }
    }

    /// One directory read for every generation of the history. A failed
    /// listing must never be taken for proof that no copy needs a sound.
    static func historyCopies(inPackage package: URL) throws -> [(file: URL, date: Date?, track: Int?)] {
        let directory = folder(in: package)
        // Older recordings can still have just an origin record.
        if FileIdentity(itemAt: directory) == nil, errno == ENOENT { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let markers = [setAsideMarker, LibraryIndexQuarantine.nameMarker], prefix = historyFileName + trackMarker
        var copies: [(file: URL, date: Date?, track: Int?)] = []
        for name in names {
            guard let marker = markers.first(where: { name.hasPrefix(historyFileName + $0) }) else { continue }
            // An invalid index is distinct from an older, unmarked copy.
            let track = name.hasPrefix(prefix) ? Int(name.dropFirst(prefix.count).prefix(while: \.isNumber)) ?? -1 : nil
            let date = LibraryIndexQuarantine.date(ofCopyNamed: name, marker: track == nil ? marker : dateMarker)
            copies.append((directory.appendingPathComponent(name), date, track))
        }
        // Names made in one second have numeric suffixes through 100.
        return copies.sortedStably {
            if $0.date != $1.date { return ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            return $0.file.lastPathComponent.compare($1.file.lastPathComponent, options: .numeric) == .orderedAscending
        }
    }

    /// Every take in the package at `package`, as paths inside it: what a
    /// history that can't be read may have used. With `setAsideTakesFolder`
    /// as the `folder`, those that were set aside.
    static func allTakes(inPackage package: URL, in folder: String = takesFolder) throws -> [String] {
        let url = package.appendingPathComponent(folder, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { !$0.hasPrefix(".") }
            .map { "\(folder)/\($0)" }
    }

    /// Copies `takes`, paths inside the package at `package`, to the folder
    /// of takes set aside, where `removeTakes` doesn't reach.
    /// - Parameter copy: Makes each copy; a test can stop it part way.
    /// - Throws: when a copy can't be made.
    static func keepTakes(
        _ takes: some Sequence<String>, inPackage package: URL,
        copyingBy copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    ) throws {
        for take in takes {
            _ = try ensureCopy(of: take, in: package, restoring: false, copyingBy: copy)
        }
    }

    /// Brings `takes`, which edits put aside use, back into the folder of takes of the package at `package`, and then does
    /// `next`, the rest of putting those edits back (FR127). The copies set aside stay.
    ///
    /// On failure undo only our additions, and only after securing a copy
    /// among the sounds set aside. A provider can have moved either one.
    /// - Returns: Whether a live sound had to be put back.
    /// - Parameter copy: Makes each copy; a test can stop it part way.
    /// - Throws: `AudioEditError.missingAudio` for a take that is in neither folder, the copy's error, or that of `next`.
    @discardableResult
    static func bringBackTakes(
        _ takes: Set<String>, inPackage package: URL,
        copyingBy copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
        then next: () throws -> Void
    ) throws -> Bool {
        var brought: [String: OriginalFileStamp] = [:]
        do {
            for take in takes {
                if let file = try ensureCopy(of: take, in: package, restoring: true, copyingBy: copy) {
                    brought[take] = OriginalFileStamp(of: file)
                }
            }
            try next()
            return !brought.isEmpty
        } catch {
            // Undo only our own additions. A writer may have replaced one
            // already. Sync has never been told of these temporary copies.
            for (take, stamp) in brought {
                let file = package.appendingPathComponent(take)
                // The saved copy could have gone in the meantime. Restore
                // it if possible, otherwise leave this take where it is.
                guard OriginalFileStamp(of: file).map(stamp.stillHoldsArchive) == true,
                      (try? keepTakes([take], inPackage: package)) != nil,
                      OriginalFileStamp(of: file).map(stamp.stillHoldsArchive) == true else { continue }
                unlink(file.path)
            }
            throw error
        }
    }

    /// A take or manifest may be absent. A folder, link or file only
    /// in the cloud cannot vouch for a backup or a section's timing.
    static func hasLocalFile(at file: URL) throws -> Bool {
        var status = stat()
        guard lstat(file.path, &status) == 0 else {
            if errno == ENOENT { return false }
            throw POSIXError(errno: errno)
        }
        guard status.st_mode & S_IFMT == S_IFREG else { throw AudioEditError.fileOutsidePackage }
        guard !DatalessFiles.isDataless(file) else { throw AudioEditError.audioInCloud }
        return true
    }

    /// Neither file may change while the other is being read. A hard
    /// link has the same bytes but would change with its source.
    private static func independentCopy(_ copy: URL, of source: URL) throws -> Bool {
        guard let a = OriginalFileStamp(of: source), let b = OriginalFileStamp(of: copy),
              a.identity != b.identity, a.stamp.byteCount == b.stamp.byteCount,
              try FileDigest.sha256(of: copy) == FileDigest.sha256(of: source) else { return false }
        return !FileImportService.isSymbolicLink(source) && !FileImportService.isSymbolicLink(copy)
            && OriginalFileStamp(of: source).map(a.stillHoldsArchive) == true
            && OriginalFileStamp(of: copy).map(b.stillHoldsArchive) == true
    }

    /// Sync can drop one name of a sound when every edit uses the other
    /// name and that file has the very same bytes, here on this device.
    /// During sync the one being retired may already have a private name.
    static func hasBothCopies(of path: String, in package: URL, retiring: URL? = nil) -> Bool {
        let take = takesFolder + "/" + (path as NSString).lastPathComponent, copy = setAsideCopy(ofTake: take)
        guard isTake(take), path == take || path == copy, !holdsLink(in: package) else { return false }
        let leaving = retiring ?? package.appendingPathComponent(path)
        let staying = package.appendingPathComponent(path == take ? copy : take)
        return DatalessFiles.withoutDownloading {
            do {
                return try hasLocalFile(at: leaving) && hasLocalFile(at: staying) && independentCopy(staying, of: leaving)
            } catch { return false }
        }
    }

    /// Back up a take before retiring it. Put Back also needs a live copy,
    /// even for a redo. Return its URL only if we made it ourselves.
    private static func ensureCopy(
        of take: String, in package: URL, restoring: Bool, copyingBy copy: (URL, URL) throws -> Void
    ) throws -> URL? {
        guard isTake(take), !holdsLink(in: package) else { throw AudioEditError.fileOutsidePackage }
        let live = package.appendingPathComponent(take), kept = package.appendingPathComponent(setAsideCopy(ofTake: take))
        return try DatalessFiles.withoutDownloading {
            let hasLive = try hasLocalFile(at: live)
            // An edit already in the rendered file can name a retired take.
            if !hasLive && !restoring { return nil }
            let hasCopy = try hasLocalFile(at: kept)
            guard hasLive || hasCopy else { throw AudioEditError.missingAudio(take) }
            if hasLive && hasCopy {
                guard try independentCopy(kept, of: live) else { throw AudioEditError.unreadableAudio }
                return nil
            }
            let (from, to) = hasLive ? (live, kept) : (kept, live)
            let folder = to.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
            // Never remove another writer's unfinished file at a predictable name.
            let staged = folder.appendingPathComponent(SavedFile.temporaryName())
            try copyWhole(from, to: to, staged: staged, copyingBy: copy)
            return hasLive ? nil : live
        }
    }

    // MARK: Keeping an Original

    /// Keeps a copy of `audioFile`, a path inside the package at `package`,
    /// as it is now, as that file's original, edited at `date`. On APFS the
    /// copy is a clone, which takes no space until the book's file is
    /// replaced. An earlier original whose record was lost (its history
    /// damaged) is never overwritten: this one takes the next free name.
    ///
    /// Elsewhere the copy takes as long as the book is large. Until it is
    /// whole it has the hidden name of a render's file (`copyWhole`).
    /// - Parameter copy: Makes the copy; a test can stop it part way.
    /// - Throws: `AudioEditError.fileOutsidePackage` for a path that could
    ///   reach elsewhere, or the copy's error.
    static func keepOriginal(
        ofAudioFile audioFile: String, inPackage package: URL, at date: Date,
        copyingBy copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    ) throws -> AudioOriginal {
        guard let source = url(of: audioFile, in: package) else {
            throw AudioEditError.fileOutsidePackage
        }
        let path = freePath(startingFrom: originalFile(forAudioFile: audioFile), in: package)
        let destination = package.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let staged = AudioEditBookRender.stagedFile(beside: source, extension: source.pathExtension)
        try copyWhole(source, to: destination, staged: staged, copyingBy: copy)
        return AudioOriginal(file: path, lastEditedAt: date)
    }

    /// Copies the file at `source` with `copy`, and gives the copy the name
    /// `destination` only once it is whole and on the disk, so that a stop
    /// never leaves half of it there (B182). Until then it is at `staged`.
    private static func copyWhole(
        _ source: URL, to destination: URL, staged: URL, copyingBy copy: (URL, URL) throws -> Void
    ) throws {
        guard try hasLocalFile(at: source), let before = OriginalFileStamp(of: source) else { throw AudioEditError.unreadableAudio }
        defer { unlink(staged.path) }
        try copy(source, staged)
        // The copy can finish after another writer replaced its source.
        guard try hasLocalFile(at: staged), try independentCopy(staged, of: source),
              let after = OriginalFileStamp(of: source), before.stillHoldsArchive(after) else { throw AudioEditError.unreadableAudio }
        SavedFile.prepareCopy(at: staged)
        try SavedFile.flushAllToDisk(at: staged)
        try FileManager.default.moveItem(at: staged, to: destination)
    }

    /// Removes the podcast chapters set aside in the package at `package`
    /// (`TextMouthPaths.podcastChaptersSetAsideFileName`), because the audio
    /// they were timed to, the original of the history that set them aside, is
    /// no longer what an undo of every edit reaches: the history started
    /// over. Nothing set aside is no error and says nothing; one that cannot
    /// be removed is left, with one line in the debug log naming the error's
    /// code and domain.
    static func discardSetAsidePodcastChapters(inPackage package: URL) {
        let url = TextMouthPaths.podcastChaptersSetAsidePath(in: package)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            StoreFetch.noteDeleted([url.lastPathComponent], in: package)
            DiagnosticLog.event(
                .storage,
                "PODCAST_CHAPTERS_DISCARDED: the audio's edit history started over, so the chapters set aside no longer fit"
            )
        } catch {
            let failure = error as NSError
            DiagnosticLog.event(
                .storage,
                "PODCAST_CHAPTERS_LEFT: the chapters set aside could not be discarded: error \(failure.code) in \(failure.domain)"
            )
        }
    }

    /// `path`, or, when something is already there, the first of
    /// "<name> 2.<ext>", "<name> 3.<ext>", … that is free.
    private static func freePath(startingFrom path: String, in package: URL) -> String {
        var candidate = path
        var number = 2
        while FileManager.default.fileExists(atPath: package.appendingPathComponent(candidate).path) {
            let file = path as NSString
            let stem = file.deletingPathExtension
            let ext = file.pathExtension
            candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            number += 1
        }
        return candidate
    }

    // MARK: Takes

    /// Keeps the audio at `source`, a punch-in's take, in the package at
    /// `package`, and returns its path there. The version control keeps its
    /// changes compressed where that loses nothing: a take of integer samples
    /// of up to 24 bits, as the Record window writes, is stored as Apple
    /// Lossless, about half the size, decoding to the very same samples. A
    /// take of floating-point samples, which Apple Lossless cannot hold, or
    /// one already compressed, is copied as it is. It is on the disk when this
    /// returns, as the recorder's own file, all there was of it, goes next
    /// (B174).
    /// - Throws: the error reading or writing the audio; nothing is left in
    ///   the package after a failure.
    static func keepTake(from source: URL, inPackage package: URL) throws -> String {
        let folder = package.appendingPathComponent(takesFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = try AVAudioFile(forReading: source)
        let stored = streamDescription(of: input.fileFormat)
        let isIntegerPCM = stored.mFormatID == kAudioFormatLinearPCM
            && stored.mFormatFlags & kAudioFormatFlagIsFloat == 0
        let bits = Int(stored.mBitsPerChannel)

        let compresses = isIntegerPCM && [16, 20, 24].contains(bits)
        let ext = compresses || source.pathExtension.isEmpty ? "caf" : source.pathExtension
        let path = "\(takesFolder)/\(UUID().uuidString).\(ext)"
        let destination = package.appendingPathComponent(path)
        do {
            if compresses {
                try compress(input, bits: bits, to: destination)
            } else {
                try FileManager.default.copyItem(at: source, to: destination)
            }
            try SavedFile.flushAllToDisk(at: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return path
    }

    /// Writes all of `input` to `destination` as Apple Lossless in a CAF
    /// file, at its own rate and channels, `bits` bits a sample, a second at
    /// a time. Integer samples of up to 24 bits pass through the float
    /// processing format exactly, since a float holds 24 bits of mantissa.
    private static func compress(_ input: AVAudioFile, bits: Int, to destination: URL) throws {
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: destination,
            settings: [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVEncoderBitDepthHintKey: bits,
            ],
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        let chunk = AVAudioFrameCount(max(format.sampleRate, 4_096))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw AudioEditError.unreadableAudio
        }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: chunk)
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
    }

    /// The stream description of `format`, copied while the format is kept
    /// alive: the pointer `AVAudioFormat.streamDescription` gives points into
    /// the format, which Swift may release as soon as the pointer is read.
    static func streamDescription(of format: AVAudioFormat) -> AudioStreamBasicDescription {
        withExtendedLifetime(format) { format.streamDescription.pointee }
    }

    /// Deletes those of `takes`, paths inside the package at `package`, that
    /// are in its folder of takes, here and with the next sync on the user's
    /// other devices. A path that names any other file is passed over, since
    /// edits.json can be edited by hand. Returns how many it deleted.
    @discardableResult
    static func removeTakes(_ takes: Set<String>, inPackage package: URL) -> Int {
        guard !takes.isEmpty, let owner = FileIdentity(itemAt: package), !holdsLink(in: package),
              let present = try? allTakes(inPackage: package) else { return 0 }
        let retiring = present.filter { takes.contains($0) && isTake($0) }
        // This applies to automatic cleanup too. An incoming edit can
        // still need the live name even when a kept copy is complete.
        guard !retiring.isEmpty, !AudioEditSetAside.isArriving(package),
              let references = try? AudioEditSetAside.References(in: package) else { return 0 }
        let removed = retiring.filter { take in
            let file = package.appendingPathComponent(take)
            guard !references.currentNeeds(take), let before = OriginalFileStamp(of: file) else { return false }
            // A kept history may have arrived without its sound. Even
            // when a save or a new edit drops redo, keep the only copy.
            if references.keptNeeds(take), (try? keepTakes([take], inPackage: package)) == nil { return false }
            return references.stillCurrent(in: package) && FileIdentity(itemAt: package) == owner
                && (try? hasLocalFile(at: file)) == true
                && OriginalFileStamp(of: file).map(before.stillHoldsArchive) == true
                && unlink(file.path) == 0
        }
        if FileIdentity(itemAt: package) == owner { StoreFetch.noteDeleted(removed, in: package) }
        return removed.count
    }
}

extension AudioEditHistoryStore {
    /// The editor needs the very same step for a place arriving late as
    /// the reader will find on disk once the save finishes.
    private static func change(of save: AudioEditUnfinishedSave, bookFile: String, bookHash: String) -> AudioEditPlaces.Change? {
        guard let move = save.move, !bookHash.isEmpty else { return nil }
        let from: AudioEditPlaces.File, to: AudioEditPlaces.File
        if let sections = move.sections {
            // A section is relative to the whole arrangement. A second
            // track may be part of the very same chapter.
            guard let old = move.bookHash, !old.isEmpty else { return nil }
            from = .init(book: old)
            to = .init(book: sections.book)
        } else if let track = AudioEditPlaces.Track.changed(from: save.before.path, to: save.after.path, in: bookFile) {
            // Even a stopped 0.6.14 save can identify both tracks. Only
            // a single file needs the old book checksum added later.
            guard let rendered = save.after.checksum, !rendered.isEmpty,
                  save.before.renderedAt == nil || save.before.checksum?.isEmpty == false else { return nil }
            from = .init(book: bookHash, track: track.before,
                         render: save.before.renderedAt == nil ? nil : save.before.checksum)
            to = .init(book: bookHash, track: track.after, render: rendered)
        } else {
            guard let old = move.bookHash, !old.isEmpty else { return nil }
            from = .init(book: old)
            to = .init(book: bookHash)
        }
        return from == to ? nil : .init(from: from, to: to, route: move.route, sections: move.sections, source: move.source)
    }

    /// Keep the exact route before clearing the stopped-save note. The lock
    /// for edits.json covers this write too. A retry after a stop is harmless.
    static func keepRoute(of save: AudioEditUnfinishedSave, in package: URL, bookFile: String, bookHash: String) throws {
        guard let change = change(of: save, bookFile: bookFile, bookHash: bookHash) else { return }
        var changes = try routes(in: package)
        guard changes.last != change else { return }
        changes.append(change)
        try SavedFile.write(JSONEncoder().encode(changes), to: AudioEditPackage.routesURL(in: package))
    }

    /// A missing list means no saved routes. Never write over a list that
    /// is unreadable or still in the cloud.
    static func routes(in package: URL) throws -> [AudioEditPlaces.Change] {
        // This read also precedes every append.
        guard !AudioEditPackage.holdsLink(in: package) else { throw AudioEditError.fileOutsidePackage }
        switch SavedFile.read(AudioEditPackage.routesURL(in: package), using: SavedFile.readWithoutDownloading) {
        case .missing: return []
        case .contents(let bytes): return try JSONDecoder().decode([AudioEditPlaces.Change].self, from: bytes)
        case .inCloud: throw AudioEditError.historyInCloud
        case .unreadable(let why): throw AudioEditError.historyUnusable(why)
        }
    }

    /// The move of the places of `book`, whose files are in `package`, along `route`, by a save over the file in place. That
    /// is the one the row names, or the one that the saves since have led to, as after a save on another device that this
    /// device's row doesn't know of yet (B503).
    static func move(of book: Book, along route: AudioEditorTimeMap.Route, in package: URL) -> AudioEditPlaces.Move {
        let newest = ((try? routes(in: package)) ?? []).reduce(book.md5Hash) { $1.from.book == $0 ? $1.to.book : $0 }
        return AudioEditPlaces.Move(of: book, along: route, over: newest)
    }

    /// Name times carried into a new import, including a narration made
    /// of sections. A folder may already have renders of its own.
    static func importedEdition(of book: Book, index: BookContentIndex) -> AudioEditPlaces.Edition? {
        if index.audioLayout == .multiFile { return edition(of: book, index: index)?.forSaving }
        return .init(book: book.md5Hash, index: index)
    }

    /// Read saved times and track names only, never the audio. The reader
    /// already has the layout. A merge needs it only for a different file
    /// or a track that may have moved in the manifest. Only the editor can
    /// vouch for a just-written file before its save is finished.
    static func edition(of book: Book, index: BookContentIndex? = nil, finishing audioFile: String? = nil) -> AudioEditPlaces.Edition? {
        guard book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return nil }
        return DatalessFiles.withoutDownloading {
            // A reader already checked its layout. Sync has only the stored
            // index, whose totals must agree before they can move a place.
            guard let layout = index ?? BookContentAnalysisService.trustedSavedIndex(for: book, audioBaseURL: nil),
                  layout.kind == .audio else { return nil }
            let package = book.tmbDirectory
            let hash = layout.audioLayout == .multiFile ? book.audioTrackSourceHash : book.md5Hash
            guard var changes = try? routes(in: package) else { return nil }
            var renders: [String: String] = [:]
            if layout.audioLayout == .multiFile || audioFile != nil {
                let folder = book.fileInPackage + "/"
                guard case .found(let history, _) = read(fromPackage: package, bookFile: book.fileInPackage) else { return nil }
                for list in history.files where list.audioFile.hasPrefix(folder) && list.lastRenderedAt != nil {
                    renders[String(list.audioFile.dropFirst(folder.count))] = list.file.checksum
                }
                // The note is still the only record of this step. Include
                // it before moving even a place from several cuts ago.
                if let audioFile, let save = history.list(for: audioFile)?.unfinishedSave,
                   let step = change(of: save, bookFile: book.fileInPackage, bookHash: hash) {
                    changes.append(step)
                    if let track = step.to.track { renders[track] = step.to.render }
                }
            }
            return AudioEditPlaces.Edition(book: hash, index: layout, changes: changes, renders: renders)
        }
    }
}
