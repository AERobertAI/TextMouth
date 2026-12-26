import Foundation
import TextMouthBase

/// Where imports keep the folders they throw away (FR02): the directories
/// they extract archives into (`ArchiveExtractionDirectory`) and the
/// packages they build before publishing them (`ImportStaging`).
///
/// While the data directory is on the volume that holds this Mac's own
/// TextMouth folder (`MachineLocalPaths.root`), both are kept there, outside
/// the data directory: a data directory in a cloud folder then never uploads
/// throwaway data, and another Mac's import never meets this Mac's leftovers
/// or has its own taken for them. Publishing a staged package is still one
/// rename into the library folder, on the same volume; iCloud Drive and File
/// Provider folders are on the startup volume too. While the data directory
/// is on another volume, both stay in it, as before, so publishing never
/// crosses volumes, and the free-space check of an extraction speaks for the
/// disk the books go to either way.
enum ImportScratchSpace {
    /// Whether the items at two locations are on one volume.
    typealias VolumeComparison = (URL, URL) -> Bool

    /// Whether imports keep their throwaway folders on this Mac: whether the
    /// data directory `dataDirectory` is on the volume of this Mac's own
    /// folder `machineLocalRoot`, as `sameVolume` tells. Tests pass their
    /// own comparison.
    static func isOnThisMac(
        dataDirectory: URL = TextMouthPaths.root,
        machineLocalRoot: URL = MachineLocalPaths.root,
        sameVolume: VolumeComparison = areOnSameVolume
    ) -> Bool {
        sameVolume(dataDirectory, machineLocalRoot)
    }

    /// Whether the items at `first` and `second`, or the nearest folders
    /// above them that exist, are on one volume
    /// (`VolumeIdentity.areOnSameVolume(_:_:)`, in TextMouthBase).
    static func areOnSameVolume(_ first: URL, _ second: URL) -> Bool {
        VolumeIdentity.areOnSameVolume(first, second)
    }

    // MARK: - The Folders

    /// The folder archives are extracted in: this Mac's Archive Extraction
    /// folder (`MachineLocalPaths.archiveExtraction`) when `onThisMac`, and
    /// otherwise the data directory's own (`inLibraryArchiveExtraction`).
    static func archiveExtractionFolder(onThisMac: Bool = isOnThisMac()) -> URL {
        onThisMac ? MachineLocalPaths.archiveExtraction : inLibraryArchiveExtraction
    }

    /// The Archive Extraction folder of the data directory, where earlier
    /// versions extracted archives, and where extraction happens while the
    /// data directory is on another volume than this Mac's folder.
    static var inLibraryArchiveExtraction: URL {
        TextMouthPaths.root.appendingPathComponent(ArchiveExtractionDirectory.folderName, isDirectory: true)
    }

    /// The folder a package to be published at `destination` is staged in:
    /// this Mac's Import Staging folder (`MachineLocalPaths.importStaging`)
    /// when `onThisMac` and the destination is in the data directory, and
    /// otherwise the folder `destination` is in, as before.
    static func stagingFolder(publishingTo destination: URL, onThisMac: Bool = isOnThisMac()) -> URL {
        let isInDataDirectory = StorageBoundary.shared.current.location.contains(destination.path)
        return onThisMac && isInDataDirectory
            ? MachineLocalPaths.importStaging
            : destination.deletingLastPathComponent()
    }

    /// Creates the scratch folder `folder` when it is not there yet, and
    /// keeps it out of Time Machine backups, since what it holds lasts only
    /// as long as an import. Failing to keep it out of backups is harmless.
    ///
    /// A folder elsewhere, such as this Mac's, is made with the folders
    /// above it. One inside the data directory is made only inside folders
    /// that are there, so an import never recreates a data directory that
    /// vanished, as a cloud folder does when its service signs out.
    /// - Throws: why the folder could not be made, such as a missing data
    ///   directory.
    static func prepareFolder(_ folder: URL) throws {
        if !isFolder(folder) {
            let isInDataDirectory = StorageBoundary.shared.current.location.contains(folder.path)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: !isInDataDirectory)
            } catch let error as CocoaError where error.code == .fileWriteFileExists && isFolder(folder) {
                // Another import made it meanwhile.
            }
        }
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
    }

    /// Whether a folder is at `url`.
    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: - What a Stop Left Half Made

    /// How long nothing in another device's half-made item may have changed
    /// before it counts as abandoned: a day, longer than any import runs.
    static let abandonedAge: TimeInterval = 24 * 60 * 60

    /// What marks a name as this device's: the last 12 digits of the ID that
    /// names its session file too (`LibrarySessionLease.macID(in:)`).
    static var deviceMark: String {
        String(LibrarySessionLease.macID(in: TextMouthRuntime.current.preferences).suffix(12))
    }

    /// A new UUID for the hidden name of an item an import or a conversion is
    /// making, ending in this device's mark. Two Macs can share a library, and
    /// each must know its own leftovers from what the other is making (B253).
    static func freshUUID() -> String {
        String(UUID().uuidString.dropLast(12)) + deviceMark
    }

    /// Whether the half-made item at `url`, which nothing in this process is
    /// making, was abandoned: this device made it, by the mark in its name, or
    /// nothing in it has changed for `abandonedAge` at `now`. Another device
    /// may still be making any other, as may be one that can't be looked into.
    static func isAbandoned(_ url: URL, now: Date = Date()) -> Bool {
        if url.lastPathComponent.contains("-\(deviceMark).") { return true }
        guard let changed = lastChange(in: url) else { return false }
        return now.timeIntervalSince(changed) > abandonedAge
    }

    /// When the item at `url`, or anything in it, last changed, by the time
    /// the file system keeps itself: a copied file has its original's date of
    /// modification. Nil when that can't be told.
    private static func lastChange(in url: URL) -> Date? {
        let key = URLResourceKey.attributeModificationDateKey
        var isWhole = true
        var items = [url]
        // Only a folder is looked into. The enumerator calls a plain file, such as a stopped conversion's, one that
        // can't be read ("Not a directory"), and that file would then never count as abandoned.
        if isFolder(url) {
            let below = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [key], errorHandler: { _, _ in
                isWhole = false
                return false
            })
            items += below?.compactMap { $0 as? URL } ?? []
        }
        var latest: Date?
        for item in items {
            guard let changed = try? item.resourceValues(forKeys: [key]).attributeModificationDate else { return nil }
            latest = max(latest ?? changed, changed)
        }
        return isWhole ? latest : nil
    }

    // MARK: - Logging

    /// How a log line names the item at `url`: by its path inside this
    /// Mac's TextMouth folder, such as "Archive Extraction/extract-…", which
    /// says which folder it was in without naming the user's home; and
    /// anywhere else as `DiagnosticLog.loggablePath(_:)` names it.
    static func loggablePath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        for prefix in DiagnosticLog.dataDirectoryPrefixes(of: MachineLocalPaths.root) where path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return DiagnosticLog.loggablePath(path)
    }
}
