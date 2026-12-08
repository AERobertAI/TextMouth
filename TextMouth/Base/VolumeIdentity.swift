import Foundation

/// Which volume an item is on, told by the volume identifiers the file system
/// gives. An import's scratch space (`ImportScratchSpace`) and an archive's
/// budget (`ArchiveLimits`, whose copies are clones only on one volume) both
/// ask, so the question lives below both (FR76); `ImportScratchSpace` keeps
/// its name for the app's callers.
package enum VolumeIdentity {
    /// Whether the items at `first` and `second`, or the nearest folders
    /// above them that exist, are on one volume, by their volume
    /// identifiers. False when either volume cannot be told, so a scratch
    /// folder whose volume is in doubt stays beside the books it is for.
    package static func areOnSameVolume(_ first: URL, _ second: URL) -> Bool {
        guard let firstVolume = volumeIdentifier(of: first),
              let secondVolume = volumeIdentifier(of: second) else { return false }
        return firstVolume.isEqual(secondVolume)
    }

    /// The identifier of the volume holding `location`, or the nearest
    /// folder above it that exists; nil when none can be read. Read with
    /// dataless files left in the cloud: only metadata is needed.
    private static func volumeIdentifier(of location: URL) -> NSObjectProtocol? {
        DatalessFiles.withoutDownloading {
            var existing = location.standardizedFileURL
            while !FileManager.default.fileExists(atPath: existing.path) {
                let parent = existing.deletingLastPathComponent()
                guard parent.path != existing.path else { return nil }
                existing = parent
            }
            return (try? existing.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier
        }
    }
}
