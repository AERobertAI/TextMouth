import Foundation
import TextMouthBase
import TextMouthParsers

/// The files other apps send, which iOS puts in the app's Inbox
/// (`Documents/Inbox`), from their arrival until the library has them (B274).
///
/// A file stays in the Inbox while it is imported, since only a scratch copy
/// of it is. Whatever ends the import, a failure, Cancel Import or TextMouth's
/// closing, the file is still here, to be tried again or removed. Two things
/// remove it: the library having all it holds, and the listener.
///
/// A value type over a folder it is given, so the Mac's tests decide every
/// case. It names the files to remove and removes none itself.
struct PhoneSentFiles {
    /// A file in the Inbox that the library doesn't have.
    struct Kept: Identifiable, Equatable, Sendable {
        let url: URL
        /// What it takes on this device.
        let bytes: Int64
        /// Its name with the extension: the Inbox holds one file of a name.
        var id: String { url.lastPathComponent }
    }

    /// Files sent together, from the hand-over of their copies on.
    private struct Batch {
        /// Each file with the path of its scratch copy, in the order they were sent.
        let items: [(file: URL, copyPath: String)]
        /// What Cancel Import cancels of them.
        let cancellation: ImportCancellation
        /// Whether the library has all that a file holds, by the file's place
        /// in `items`, for each file whose import has ended.
        var ends: [Int: Bool] = [:]
    }

    /// The Inbox; nil without one, when nothing counts as sent.
    let inbox: URL?
    /// The files handed over since the last `settle()`.
    private var batches: [Batch] = []

    /// The files of `inbox`, none handed over yet.
    init(inbox: URL?) {
        self.inbox = inbox
    }

    // MARK: Looking

    /// Whether `url` is the app's own copy, in its Inbox. A file opened in
    /// place is another app's, and is never touched.
    func isSent(_ url: URL) -> Bool {
        inbox.map { PhoneImportCopyPlan.isInside(url, folder: $0) } ?? false
    }

    /// Those of `urls` that were sent and are still in the Inbox.
    func stillHere(_ urls: [URL]) -> [URL] {
        urls.filter { isSent($0) && FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The files of the Inbox named `names` that are still there.
    func files(named names: [String]) -> [URL] {
        guard let inbox else { return [] }
        return stillHere(names.map { inbox.appendingPathComponent($0) })
    }

    /// The files handed over whose fate `settle()` has yet to decide.
    var underWay: [URL] { batches.flatMap { $0.items.map(\.file) } }

    /// Everything in `inbox`, by name, with its size. It reads the disk, so
    /// it is called off the main thread.
    static func list(in inbox: URL?) -> [Kept] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        let found = inbox.flatMap {
            try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        } ?? []
        return found.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            let isFolder = values?.isDirectory == true
            return Kept(url: url, bytes: isFolder ? PublicationFolder.byteCount(of: url) : Int64(values?.fileSize ?? 0))
        }
        .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    // MARK: Following an Import

    /// Notes that `files`, sent together, were copied to `copies`, in the same
    /// order, which are now handed to the library. `cancellation` is what
    /// Cancel Import cancels of that import.
    mutating func handOver(_ files: [URL], copiedTo copies: [URL], cancellation: ImportCancellation) {
        guard files.contains(where: isSent) else { return }
        let paths = copies.map(\.standardizedFileURL.path)
        batches.append(Batch(items: Array(zip(files, paths)), cancellation: cancellation))
    }

    /// Notes how the import of `source` ended, a scratch copy or a file in
    /// one: `cameIn` when the library has all it holds. One failure among a
    /// folder's files counts for the folder.
    /// - Returns: The sent file it was copied from; nil for any other.
    mutating func ended(_ source: URL, cameIn: Bool) -> URL? {
        let path = source.standardizedFileURL.path
        for batch in batches.indices.reversed() {
            guard let place = batches[batch].items.firstIndex(where: {
                path == $0.copyPath || path.hasPrefix($0.copyPath + "/")
            }) else { continue }
            batches[batch].ends[place] = cameIn && batches[batch].ends[place] ?? true
            let file = batches[batch].items[place].file
            return isSent(file) ? file : nil
        }
        return nil
    }

    /// Forgets the files handed over, whose imports are all over, and names
    /// those the library has, which can be removed.
    ///
    /// Nothing tells of a file that came in as part of another's book: a
    /// playlist's track, a transcript, a page file. It shares the fate of
    /// those sent with it, and stays unless every one of them came in. Of a
    /// file sent again the last import decides.
    mutating func settle() -> [URL] {
        // By name, since iOS and a listing of the Inbox spell one path in two ways.
        var fates: [String: (file: URL, cameIn: Bool)] = [:]
        for batch in batches {
            let allCameIn = !batch.cancellation.isCancelled && !batch.ends.isEmpty && !batch.ends.values.contains(false)
            for (place, item) in batch.items.enumerated() where isSent(item.file) {
                fates[item.file.lastPathComponent] = (item.file, batch.ends[place] ?? allCameIn)
            }
        }
        batches = []
        return fates.values.filter(\.cameIn).map(\.file)
    }
}
