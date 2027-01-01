import AVFoundation
import Darwin
import TextMouthBase
import TextMouthParsers

// MARK: - Where Takes Are Recorded

extension MachineLocalPaths {
    /// Takes being recorded, and takes not yet saved as books: this Mac's
    /// own, on the startup volume, never synced, and inside the sandbox
    /// under hosted tests. A take saved as a book is copied into the book's
    /// package and removed from here.
    static var recordings: URL {
        root.appendingPathComponent("Recordings", isDirectory: true)
    }
}

// MARK: - A Take

/// One take: the file a recording wrote, 16-bit linear PCM in a Core Audio
/// Format (CAF) file, the one format the research found still readable
/// after a recording is cut off as a crash would cut it, and what is known
/// about it.
struct RecordedTake: Equatable, Sendable {
    /// The take's CAF file.
    let url: URL
    /// When recording started.
    let startedAt: Date
    /// How long the take lasts, in seconds, pauses left out.
    let duration: TimeInterval
    /// The name of the microphone it was recorded from; empty when it is
    /// not known, as for a take left behind (`RecoveredTake`).
    let deviceName: String
    /// The moments marked while it was recorded (Add Marker), in seconds
    /// into the take, which become the audiobook's chapters; none for a take
    /// with no marker.
    var markers: [TimeInterval] = []
}

// MARK: - A Take Left Behind

/// A take a recording left in this Mac's Recordings folder that no window
/// owns (FR04), neither the Record window nor an audio editor recording a
/// punch-in (`RecordingService.takesInUse`): one a crash or a forced quit
/// cut off, which its format keeps readable up to where it stopped, or one
/// whose save failed after its window closed. The Record window lists each
/// under "Recovered recordings", to save as an audiobook or to discard;
/// nothing deletes one on its own.
struct RecoveredTake: Identifiable, Equatable, Sendable {
    /// The take's file.
    let url: URL
    /// When recording started, read from the file's name, or, for a name of
    /// another form, the file's creation date.
    let startedAt: Date
    /// How long its audio lasts, in seconds; nil when no audio can be read
    /// from it, as from a take cut off before any sound reached its file.
    let duration: TimeInterval?
    /// The moments marked before it was cut off, read from the file beside
    /// it (`RecordingTakeFiles.markers(for:)`); none when it has none.
    var markers: [TimeInterval] = []

    var id: URL { url }

    /// The take, to save as an audiobook; nil when it holds no audio. Which
    /// microphone recorded it is not known. Markers past its end, which a
    /// cut-off file can have, are left out.
    var take: RecordedTake? {
        guard let duration, duration > 0 else { return nil }
        return RecordedTake(
            url: url,
            startedAt: startedAt,
            duration: duration,
            deviceName: "",
            markers: markers.filter { $0 < duration }
        )
    }
}

// MARK: - Take Files

/// Naming, measuring, finding, and removing the files takes are recorded
/// into.
enum RecordingTakeFiles {
    /// The extension of every take's file (`PackageFileNames.recordingTakeExtension`).
    static let fileExtension = PackageFileNames.recordingTakeExtension

    /// What every take's name starts with, before when it started.
    private static let namePrefix = "Take " // l10n: no (a take's file name, which is matched when takes are found again)

    /// How a take's name gives when it started: to the second, in this Mac's
    /// time zone, with dots between the hours, minutes, and seconds, as a
    /// name may not hold a colon.
    private static let nameDateFormat = "yyyy-MM-dd HH.mm.ss"

    /// The formatter of the start in a take's name, in the format above.
    private static func nameDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = nameDateFormat
        return formatter
    }

    /// A new take's file in `folder`, which is created when missing, named
    /// for when the take started, as "Take 2026-10-04 06.30.12 1A2B3C4D.caf",
    /// so a person looking in the folder can tell takes apart. The last
    /// part keeps two takes started in the same second apart: capture
    /// refuses to record into a file that exists.
    static func newTakeURL(startedAt: Date, in folder: URL = MachineLocalPaths.recordings) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = UUID().uuidString.prefix(8)
        let name = "\(namePrefix)\(nameDateFormatter().string(from: startedAt)) \(suffix).\(fileExtension)"
        return folder.appendingPathComponent(name)
    }

    /// When the take named `name` started, read from its name in this Mac's
    /// time zone, as the name was written (`newTakeURL`); nil for a name of
    /// another form.
    static func startDate(fromName name: String) -> Date? {
        guard name.hasPrefix(namePrefix) else { return nil }
        let date = name.dropFirst(namePrefix.count).prefix(nameDateFormat.count)
        return nameDateFormatter().date(from: String(date))
    }

    /// The file a take's save encodes it into, beside the take, before the
    /// book's import copies it into the package.
    static func encodingURL(for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension("m4a")
    }

    /// The file a save writes a take's encoding into once more, with its
    /// markers as chapters, before it takes the encoding's place
    /// (`RecordingEncoder.addChapters`).
    static func chapteredEncodingURL(for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension("chapters.m4a")
    }

    /// How long the audio in the take file at `url` lasts, in seconds, read
    /// from the file itself; nil when it cannot be read as audio.
    static func duration(of url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 else { return nil }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    /// Once capture lets go, measure the take and remove only a file known
    /// to be empty. A failed start can leave sound, even with a bad header.
    /// Read the file off the main thread.
    static func measureAndRemoveEmptyTake(at url: URL) -> TimeInterval? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let seconds = duration(of: url) {
            if seconds > 0 { return seconds }
            if seconds == 0 { remove(url) }
        } else if (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == 0 {
            remove(url)
        }
        return nil
    }

    /// Removes the file at `url`, if it is there: a take, or the encoding a
    /// save made beside one. With a take go the markers kept beside it; an
    /// encoding's removal leaves them, since its take may be kept for Save
    /// Again.
    static func remove(_ url: URL) {
        // A folder can occupy any of these names and block a save. Never
        // remove its contents, or orphan a take by deleting its markers
        // when the take itself could not be removed.
        guard unlink(url.path) == 0 || errno == ENOENT else { return }
        if url.pathExtension.lowercased() == fileExtension {
            unlink(markersURL(for: url).path)
        }
    }

    // MARK: Markers

    /// The extension of the file that keeps a take's markers beside it.
    static let markersFileExtension = "markers"

    /// The file beside the take at `take` that keeps its markers while it is
    /// recorded: "Take 2026-10-04 06.30.12 1A2B3C4D.markers".
    static func markersURL(for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension(markersFileExtension)
    }

    /// One round-trippable number of seconds per line. The newline commits
    /// the number, so recovery can ignore an interrupted append (FU168).
    private static func markerLine(_ time: TimeInterval) -> String {
        "\(time)\n" // l10n: no (a line of the recording's marker file)
    }

    /// Read or append only to a regular file. A symbolic link could give
    /// another take's markers, and a pipe must never hold up recovery.
    private static func openMarkers(for take: URL, appendingAt offset: Int? = nil) -> FileHandle? {
        let url = markersURL(for: take)
        let access = offset == nil ? O_RDONLY : O_WRONLY | O_APPEND
        let descriptor = Darwin.open(url.path, access | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        // Never change a second hard link or append after a partial write.
        if let offset, info.st_nlink != 1 || info.st_size != offset { return nil }
        return file
    }

    /// Add just the new time after the preceding complete line.
    static func appendMarker(_ time: TimeInterval, for take: URL, after offset: Int) throws -> Int {
        guard let file = openMarkers(for: take, appendingAt: offset) else { throw CocoaError(.fileWriteUnknown) }
        let data = Data(markerLine(time).utf8)
        try file.write(contentsOf: data)
        try file.close()
        return offset + data.count
    }

    /// Start the file or repair it after a failed append. The next write
    /// needs the length in bytes, or nil to try a repair again.
    @discardableResult
    static func writeMarkers(_ markers: [TimeInterval], for take: URL) -> Int? {
        do {
            return try replaceMarkers(markers, for: take)
        } catch {
            DiagnosticLog.event(.playback, "RECORDING_MARKERS_NOT_KEPT: \(error.logSummary)")
            return nil
        }
    }

    /// Before releasing a take to recovery, repair a missed marker write.
    /// A cut-off take may still have more markers on disk than the audio
    /// allows. Never shorten that list just because a save skipped its end.
    static func ensureMarkers(for take: RecordedTake) async throws {
        try await Task.detached(priority: .utility) {
            guard !markers(for: take.url).starts(with: take.markers) else { return }
            _ = try replaceMarkers(take.markers, for: take.url)
        }.value
    }

    /// Replace the list atomically. A caller relying on it for the only
    /// copy of the markers needs to know when this fails.
    private static func replaceMarkers(_ markers: [TimeInterval], for take: URL) throws -> Int {
        let data = Data(markers.map(markerLine).joined().utf8)
        try SavedFile.write(data, to: markersURL(for: take))
        return data.count
    }

    /// The markers kept beside the take at `take`, in order: none when the
    /// file is missing or is not a list of times, and never a time that is
    /// negative or not a number.
    static func markers(for take: URL) -> [TimeInterval] {
        guard let file = openMarkers(for: take) else { return [] }
        defer { try? file.close() }
        guard let data = try? file.readToEnd() else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        let times: [TimeInterval]
        if text.first(where: { !$0.isWhitespace }) == "[" {
            // Older versions saved the entire list as one JSON array.
            times = (try? JSONDecoder().decode([TimeInterval].self, from: data)) ?? []
        } else {
            guard let end = text.lastIndex(of: "\n") else { return [] }
            times = text[..<end].split(separator: "\n").compactMap { TimeInterval($0) }
        }
        return times.filter { $0.isFinite && $0 >= 0 }.sorted()
    }

    // MARK: Takes Left Behind

    /// The takes in `folder`, every take file there but those named in
    /// `owned`, oldest first, each with when it started and how long it
    /// lasts, read from its file. Hidden files and files of other kinds are
    /// left out, among them the encoding a save cut off left beside its take.
    /// Deletes nothing. Reads files: call it off the main thread.
    static func leftovers(in folder: URL = MachineLocalPaths.recordings, excluding owned: Set<URL> = []) -> [RecoveredTake] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let ownedPaths = Set(owned.map(path(of:)))
        return names
            .filter { !$0.hasPrefix(".") && ($0 as NSString).pathExtension.lowercased() == fileExtension }
            .sortedStably()
            .map { folder.appendingPathComponent($0) }
            // A link may name a live punch-in, and a directory or pipe
            // is never a take. Check the entry before opening it as audio.
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .filter { !ownedPaths.contains(path(of: $0)) }
            .map { RecoveredTake(url: $0, startedAt: startDate(of: $0), duration: duration(of: $0), markers: markers(for: $0)) }
            .sortedStably { $0.startedAt < $1.startedAt }
    }

    /// `leftovers(in:excluding:)`, read on a thread of its own, so the main
    /// thread never waits on the files.
    static func readLeftovers(in folder: URL = MachineLocalPaths.recordings) async -> [RecoveredTake] {
        await Task.detached(priority: .utility) { leftovers(in: folder) }.value
    }

    /// The takes in `folder` that launch offers to save or discard: those
    /// read from it, less the ones in `inUse`, which a recorder holds, as an
    /// audio editor recording a punch-in does. What recorders hold is asked
    /// after the files are read, so a take started meanwhile is never taken
    /// for one left behind.
    @MainActor
    static func readLeftBehind(
        in folder: URL = MachineLocalPaths.recordings,
        inUse: @MainActor () -> Set<URL> = { RecordingService.takesInUse }
    ) async -> [RecoveredTake] {
        let found = await readLeftovers(in: folder)
        let held = inUse()
        return found.filter { !held.contains($0.url.standardizedFileURL) }
    }

    /// When the take at `url` started: from its name, or else when its file
    /// was created, or else last changed.
    private static func startDate(of url: URL) -> Date {
        if let date = startDate(fromName: url.lastPathComponent) {
            return date
        }
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? Date(timeIntervalSince1970: 0)
    }

    /// `url`'s path with links resolved, as two spellings of one file, such
    /// as /var and /private/var, compare.
    private static func path(of url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
