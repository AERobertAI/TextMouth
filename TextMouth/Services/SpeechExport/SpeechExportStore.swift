import CryptoKit
import Foundation
import os
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// What a speech export was asked for, noted beside the chapters it keeps
/// (`SpeechExportStore.write(_:)`), so that the Export dialog can offer to go
/// on with it (FR29). The key of the chapters can't be read back.
struct SpeechExportNote: Codable, Equatable, Sendable {
    /// The book.
    var bookID: UUID
    /// Its title, by which the dialog of another book names it.
    var bookTitle: String
    /// The part of the book spoken.
    var range: SpeechExportRange
    /// The speed, in words per minute.
    var wordsPerMinute: Double
    /// The pitch multiplier.
    var pitch: Double
    /// The format of the audio file.
    var format: SpeechExportFormat
    /// How many chapters the file is to have, spoken or not.
    var chapterCount: Int
}

/// The length and format of the whole chapters in the cache. The writer
/// joins files of one rate and channel count, with the gaps already in
/// their frame counts. Until the first chapter, use the voice estimate.
struct SpeechExportRecording: Equatable, Sendable {
    var chapters = 0
    var frames: Int64 = 0
    var sampleRate = SpeechExportSpace.estimatedFramesPerSecond
    var channels = 1

    /// Divide once, so fractional chapters never round up separately.
    var seconds: TimeInterval { Double(frames) / sampleRate }
}

/// The chapters that an export left in the store, and the note of what they
/// are of (`SpeechExportStore.kept(in:)`).
struct SpeechExportKept: Equatable, Sendable {
    /// The key they are kept under.
    let key: String
    /// What the export was asked for.
    let note: SpeechExportNote
    /// What the chapters themselves tell us, without relying on the note.
    let recording: SpeechExportRecording
    /// How many chapters are spoken, from the first. At least one.
    var spoken: Int { recording.chapters }
    /// The size of their files together.
    let byteCount: Int64
}

/// The chapters one speech export (FMT43) has spoken, each kept in an audio
/// file of its own in this Mac's or iPhone's Caches folder (never the
/// library) until that export finishes, another export replaces them, or a
/// week passes (`launchKeepDuration`), so that an export stopped partway, by
/// a quit too, goes on from its next chapter (the user's answer to question
/// 19, and FR29).
///
/// One export's chapters are kept in a folder named by its `key`, which
/// changes with anything that changes how they sound, so kept chapters are
/// only ever used again by an export that would speak them the same way.
/// Each chapter is spoken into its part file ("0001.partial.caf") and given
/// its own name ("0001.caf") only once it is whole (`finishChapter(_:in:replacing:)`), so
/// a file with a chapter's name is a finished chapter. One export runs at a
/// time (`claim()`), and opening its store (`open()`) removes every other
/// export's folder, so the Caches folder holds one export's chapters at most.
struct SpeechExportStore: Sendable {
    /// The folder every export's kept chapters are under.
    let root: URL
    /// The name of this export's folder: a key that
    /// `key(bookID:voiceIdentifier:wordsPerMinute:pitch:sections:)` made.
    let key: String

    /// The folder the app keeps exports' chapters under: "Speech Export" in
    /// this Mac's Caches folder, which Time Machine leaves out of backups and
    /// macOS may empty when the disk runs low. Under hosted tests it is in
    /// the test sandbox, as `MachineLocalPaths.caches` is.
    static var liveRoot: URL {
        MachineLocalPaths.caches.appendingPathComponent("Speech Export", isDirectory: true)
    }

    /// The folder this export's chapters are kept in.
    var folder: URL {
        root.appendingPathComponent(key, isDirectory: true)
    }

    // MARK: - The Key

    /// What the key is made from first. Raising its number makes every
    /// chapter an earlier TextMouth kept unusable, as a change to what the
    /// key covers, or to how chapters are written, needs.
    private static let keyVersion = "TextMouth speech export 1" // l10n: no (a stored key's version, never shown)

    /// What decides whether kept chapters can be used again: the book; the
    /// voice, speed, and pitch; and the sections to speak, each given as its
    /// title, then its texts. Changing any of them changes the key, and so
    /// the folder, and the chapters are spoken afresh.
    ///
    /// The key is the first 16 bytes of a SHA-256 digest, in lowercase
    /// hexadecimal (32 characters), over: the key's version; the book ID's
    /// `uuidString`; the voice identifier, or "" for none; the speed and the
    /// pitch, each as `String(_:)` writes it; the number of sections; and for
    /// each section the number of its strings, then each string. Each string
    /// goes in as its UTF-8 length, then its bytes, and each number as
    /// itself, every length and number in 8 bytes, least significant first,
    /// so that no two inputs can run together: ["a", "bc"] is not
    /// ["ab", "c"], and a section split in two is not the section whole.
    static func key(
        bookID: UUID,
        voiceIdentifier: String?,
        wordsPerMinute: Double,
        pitch: Double,
        sections: [[String]], pauses: [TimeInterval] = []
    ) -> String {
        var digest = KeyDigest()
        digest.add(keyVersion)
        digest.add(bookID.uuidString)
        digest.add(voiceIdentifier ?? "")
        digest.add(String(wordsPerMinute))
        digest.add(String(pitch))
        digest.add(sections.count)
        for section in sections {
            digest.add(section.count)
            for text in section {
                digest.add(text)
            }
        }
        // Preserve old interrupted exports whenever the resulting gaps match.
        if pauses.contains(where: { $0 != SpeechExportJob.chapterGap }) {
            for pause in pauses { digest.add(String(pause)) }
        }
        return digest.hexadecimalPrefix(byteCount: 16)
    }

    // MARK: - The Chapter Files

    /// What ends a finished chapter's file name.
    private static let chapterSuffix = ".caf"
    /// What ends the file name of a chapter being spoken. It keeps the `caf`
    /// extension, from which `AVAudioFile` knows what kind of file to write.
    private static let partSuffix = ".partial.caf"

    /// The file name of chapter `index` (counted from 0) once it is whole:
    /// its number from 1, in four digits at least ("0001.caf").
    func chapterName(_ index: Int) -> String {
        Self.number(index) + Self.chapterSuffix
    }

    /// The file of chapter `index` once it is whole.
    func chapterURL(_ index: Int) -> URL {
        folder.appendingPathComponent(chapterName(index), isDirectory: false)
    }

    /// The file chapter `index` is spoken into ("0001.partial.caf"), which
    /// `finishChapter(_:in:replacing:)` gives the chapter's own name once it is whole.
    func partURL(_ index: Int) -> URL {
        folder.appendingPathComponent(Self.number(index) + Self.partSuffix, isDirectory: false)
    }

    /// Chapter `index`'s number from 1, in four digits at least: "0001".
    private static func number(_ index: Int) -> String {
        String(format: "%04d", index + 1)
    }

    /// The index of the chapter whose finished file is named `name`, or nil
    /// when `name` is not a finished chapter's name ("0001.partial.caf",
    /// "1.caf", "notes.txt").
    private func chapterIndex(ofName name: String) -> Int? {
        guard name.hasSuffix(Self.chapterSuffix),
              let number = Int(name.dropLast(Self.chapterSuffix.count)),
              number > 0 else { return nil }
        // A name is a chapter's only when it is exactly the one
        // `chapterName(_:)` gives it, so "00001.caf" and "+0001.caf" name no
        // chapter.
        return chapterName(number - 1) == name ? number - 1 : nil
    }

    // MARK: - Opening and Finishing

    /// Either directory may be absent before the space check. Keep the
    /// identities across that wait and, once opened, through delivery.
    struct Folders: Equatable, Sendable {
        let root: BookExportService.ItemIdentity?
        let chapters: BookExportService.ItemIdentity?
    }

    /// A link at either level would take cleanup outside this cache.
    /// A different directory in its place belongs to whoever put it there.
    @discardableResult
    func checkFolders(matching expected: Folders? = nil) throws -> Folders {
        /// Check the parent first, before looking inside it.
        func directory(_ url: URL) throws -> BookExportService.ItemIdentity? {
            guard let item = BookExportService.ItemIdentity(ofItemAt: url) else { return nil }
            guard item.kind == S_IFDIR else { throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: url]) }
            return item
        }
        let found = Folders(root: try directory(root), chapters: try directory(folder))
        if let expected, found != expected { throw CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: folder]) }
        return found
    }

    /// Makes this export's folder ready, and counts the chapters kept in it,
    /// which the export goes on after.
    ///
    /// It makes `root` and `folder`; removes everything else in `root` (any
    /// other export's kept chapters, and anything else); removes every part
    /// file in `folder`, each a chapter a Stop, a failure, or a quit cut off
    /// midway; and counts the chapters kept, from the first, while each opens
    /// as audio holding at least one frame. The first that does not ends the
    /// count, and it and every chapter after it are removed, so the chapters
    /// kept are exactly the first `count`, and the next to speak is chapter
    /// `count`.
    ///
    /// Removing is done as far as it can be: what cannot be removed is left
    /// for a launch's sweep, and a chapter's file left where the next chapter
    /// goes is replaced by `finishChapter(_:in:replacing:)`.
    /// - Returns: How many chapters are kept, from the first.
    /// - Throws: A refusal or Stop before discarding anything, or the file
    ///   system's error when a folder can't be made or read.
    func open(
        upTo limit: Int = .max, cancellation: BookExportCancellation? = nil,
        checkingSpace: (SpeechExportRecording) throws -> Void = { _ in }
    ) throws -> Int {
        /// Remember individual files as well as the folders. A replacement
        /// chapter would otherwise count as speech we had already measured.
        func contents(of directory: URL, present: Bool) throws -> [URL: BookExportService.ItemIdentity] {
            guard present else { return [:] }
            var items: [URL: BookExportService.ItemIdentity] = [:]
            for item in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try cancellation?.checkCancelled()
                guard let identity = BookExportService.ItemIdentity(ofItemAt: item) else { throw CocoaError(.fileNoSuchFile) }
                items[item] = identity
            }
            return items
        }

        // An export that cannot fit must leave the previous export available.
        let before = try checkFolders()
        let exports = try contents(of: root, present: before.root != nil)
        let chapters = try contents(of: folder, present: before.chapters != nil)
        let recording = wholeChapters(upTo: limit, cancellation: cancellation)
        let count = recording.chapters
        try cancellation?.checkCancelled()
        try checkingSpace(recording)
        try cancellation?.checkCancelled()
        // A volume or file provider may have taken time to answer.
        try checkFolders(matching: before)
        guard try contents(of: root, present: before.root != nil) == exports,
              try contents(of: folder, present: before.chapters != nil) == chapters else {
            throw CocoaError(.fileWriteFileExists)
        }
        try checkFolders(matching: before)
        try cancellation?.checkCancelled()
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        // One export's chapters are kept at a time: another export's, and
        // anything else in the root, go.
        for (item, identity) in exports where item.lastPathComponent != key {
            BookExportService.removeItem(at: item, ifStill: identity)
        }

        // Speak partial chapters and everything beyond the first gap again.
        for (item, identity) in chapters {
            let name = item.lastPathComponent
            if name.hasSuffix(Self.partSuffix) || chapterIndex(ofName: name).map({ $0 >= count }) == true {
                BookExportService.removeItem(at: item, ifStill: identity)
            }
        }
        return count
    }

    /// Count and measure the consecutive whole chapters in one pass.
    /// Nothing beyond the requested export belongs in its estimate.
    private func wholeChapters(upTo limit: Int, cancellation: BookExportCancellation? = nil) -> SpeechExportRecording {
        var recording = SpeechExportRecording()
        var first: SpeechExportEncoder.ChapterAudio?
        // The encoder and the store must agree on what they can read.
        // Otherwise a damaged file is kept and fails every retry.
        while recording.chapters < limit, cancellation?.isCancelled != true,
              let file = try? SpeechExportEncoder.ChapterAudio(reading: chapterURL(recording.chapters)), file.frames > 0 {
            if let first {
                // A voice update can change its output without changing its
                // identifier. Neither side of a format change is known to
                // match the next run, so start that recording afresh.
                do {
                    try file.checkFormat(against: first)
                } catch {
                    return SpeechExportRecording()
                }
            } else {
                first = file
                recording.sampleRate = file.sampleRate
                recording.channels = Int(file.channelCount)
            }
            recording.frames = recording.frames.clampedPlus(file.frames)
            recording.chapters += 1
        }
        return recording
    }

    /// Gives chapter `index`, spoken whole into its part file, its own name,
    /// replacing only an unchanged file left over when speaking began.
    /// - Throws: The file system's error when the part can't be moved, or a
    ///   file in its way can't be removed.
    func finishChapter(_ index: Int, in opened: Folders, replacing previous: BookExportService.ItemIdentity? = nil) throws {
        try checkFolders(matching: opened)
        guard BookExportService.ItemIdentity(ofItemAt: partURL(index))?.kind == S_IFREG else {
            throw AudioEditError.unreadableAudio
        }
        let chapter = chapterURL(index)
        if previous?.kind == S_IFREG {
            BookExportService.removeItem(at: chapter, ifStill: previous)
        }
        try BookExportService.requireUnusedName(at: chapter)
        try FileManager.default.moveItem(at: partURL(index), to: chapter)
    }

    /// Only the directory this job opened belongs to it. A file might
    /// have arrived beside it, or delivery might have outlived the cache.
    func removeAll(ifStill opened: Folders) {
        guard let parent = opened.root, BookExportService.ItemIdentity(ofItemAt: root) == parent else { return }
        BookExportService.removeItem(at: folder, ifStill: opened.chapters)
        FolderContents.removeIfEmpty(root)
    }

    /// Removes the chapters kept under `root`, as the listener asks in the
    /// Export dialog (FR29). None, where macOS has cleared them away, is as good.
    /// - Throws: `SpeechExportError.busy` while an export uses them, or the file
    ///   system's error.
    static func discard(in root: URL) throws {
        guard claim() else { throw SpeechExportError.busy }
        defer { release() }
        do { try FileManager.default.removeItem(at: root) } catch CocoaError.fileNoSuchFile {}
    }

    // MARK: - The Note Beside the Chapters

    /// The file that holds this export's note, among its chapters.
    private var noteURL: URL {
        folder.appendingPathComponent("Export.json", isDirectory: false)
    }

    /// Notes beside the chapters what they are of. Without the note the next
    /// export goes on from them all the same, and only the dialog can't tell of
    /// them, so an export goes on when it can't be written.
    func write(_ note: SpeechExportNote) {
        try? SavedFile.write(JSONEncoder().encode(note), to: noteURL)
    }

    /// The chapters kept under `root`, for the Export dialog to tell of; nil
    /// when none is whole, or their note is missing or can't be read. It changes
    /// nothing and claims nothing, so an export may begin meanwhile.
    static func kept(in root: URL) -> SpeechExportKept? {
        guard BookExportService.ItemIdentity(ofItemAt: root)?.kind == S_IFDIR else { return nil }
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return keys.firstResult { SpeechExportStore(root: root, key: $0).kept }
    }

    /// This export's chapters with their note, as `kept(in:)` says.
    private var kept: SpeechExportKept? {
        guard BookExportService.ItemIdentity(ofItemAt: folder)?.kind == S_IFDIR,
              BookExportService.ItemIdentity(ofItemAt: noteURL)?.kind == S_IFREG,
              let bytes = try? Data(contentsOf: noteURL),
              let note = try? JSONDecoder().decode(SpeechExportNote.self, from: bytes) else { return nil }
        let recording = wholeChapters(upTo: note.chapterCount)
        guard recording.chapters > 0 else { return nil }
        let byteCount = (0..<recording.chapters).reduce(Int64(0)) { $0.clampedPlus(BookExportService.byteCount(of: chapterURL($1))) }
        return SpeechExportKept(key: key, note: note, recording: recording, byteCount: byteCount)
    }

    // MARK: - One Export at a Time

    /// Whether an export holds the store, process-wide.
    private static let claimed = OSAllocatedUnfairLock(initialState: false)

    /// Claims the store for one export, which releases it when it ends,
    /// however it ends (`release()`).
    /// - Returns: True when it is claimed now; false while another export
    ///   holds it.
    static func claim() -> Bool {
        claimed.withLock { isClaimed in
            guard !isClaimed else { return false }
            isClaimed = true
            return true
        }
    }

    /// Lets the store go, for the next export to claim.
    static func release() {
        claimed.withLock { $0 = false }
    }

    // MARK: - The Launch Sweep

    /// How long the launch sweep keeps an export's spoken chapters, on the Mac and the iPhone: a week since the last of
    /// them was begun or finished. A quit, a crash, or iOS may end TextMouth in the middle of a ten-hour book, and the
    /// next export of the same goes on from its chapters.
    static let launchKeepDuration: TimeInterval = 7 * 24 * 60 * 60

    /// Removes from `root` every export's folder, and any other file, that last changed longer than
    /// `launchKeepDuration` before `now`, unless an export holds the store and is using it. A chapter begun or finished
    /// changes its export's folder.
    static func sweep(root: URL = liveRoot, now: Date = Date()) {
        guard claim() else { return }
        defer { release() }
        guard BookExportService.ItemIdentity(ofItemAt: root)?.kind == S_IFDIR else { return }
        let files = FileManager.default
        let entries = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for entry in entries {
            let changed = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let changed, now.timeIntervalSince(changed) <= launchKeepDuration { continue }
            try? files.removeItem(at: entry)
        }
    }

    /// Runs `sweep()` once, off the main thread at utility priority. It does
    /// nothing in hosted tests, as the other launch sweeps do nothing there,
    /// so it never holds the store while a test claims it.
    /// - Parameters:
    ///   - isHostedTest: Whether this is a hosted test run.
    ///   - completion: Called on the background queue when the sweep has
    ///     finished (tests wait on it); not called when nothing is run.
    static func sweepInBackground(
        isHostedTest: Bool = TextMouthRuntime.current.isHostedTest,
        completion: (@Sendable () -> Void)? = nil
    ) {
        guard !isHostedTest else { return }
        DispatchQueue.global(qos: .utility).async {
            sweep()
            completion?()
        }
    }
}

// MARK: - The Key's Digest

/// A SHA-256 digest fed strings and numbers so that no two of them can run
/// together: each number as its 8 bytes, least significant first, and each
/// string as its UTF-8 length, so fed, then its bytes.
private struct KeyDigest {
    /// The digest of everything fed so far.
    private var hasher = SHA256()

    /// Feeds `number` as its 8 bytes, least significant first.
    mutating func add(_ number: Int) {
        withUnsafeBytes(of: Int64(number).littleEndian) { hasher.update(bufferPointer: $0) }
    }

    /// Feeds `text`'s UTF-8 length, then its UTF-8 bytes.
    mutating func add(_ text: String) {
        let bytes = Data(text.utf8)
        add(bytes.count)
        hasher.update(data: bytes)
    }

    /// The first `byteCount` bytes of the digest, each as two lowercase
    /// hexadecimal digits.
    func hexadecimalPrefix(byteCount: Int) -> String {
        hasher.finalize().prefix(byteCount).lowercaseHex
    }
}
