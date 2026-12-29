import Foundation
import TextMouthArchives
import ZIPFoundation

/// A ZIP archive that may hold a Kindle book: a `.kfx-zip` (calibre's bundle
/// of a book's containers) or a Kindle Create package (`.kpf`). This looks
/// at the archive's member names and their first bytes only, to say which it
/// is and whether it is copy-protected; it never extracts a member whole.
package enum KFXPackage {

    /// The most members looked at: a book's set holds a handful of files, so
    /// an archive with more is no Kindle book's, and walking its central
    /// directory further is the work a hostile file would ask for.
    package static let maximumMembers = 4_096

    /// What an archive's members show.
    package enum Kind: Equatable {
        /// A member starts with the protected mark, or is a voucher.
        case protected
        /// A member is a `.kdf` database: a Kindle Create package.
        case kindleCreate
        /// At least one member is a KFX container: a set of containers.
        case containers
        /// None of the above.
        case other
    }

    /// Stops an extraction once the first bytes of a member are in hand.
    private struct EnoughBytes: Error {}

    /// The kind of the archive at `url`, from its members' names and the
    /// first bytes of each.
    /// - Throws: `MOBIError.damaged` for an archive that cannot be opened,
    ///   that lists more than `maximumMembers`, or that could be read only in
    ///   part (`ArchiveListing`, B76) when no member before that is protected.
    package static func kind(ofArchiveAt url: URL) throws -> Kind {
        let archive = try openArchive(at: url)
        var holdsContainer = false
        var listed = 0
        var members = 0
        var isKindleCreate = false
        for entry in archive.entries {
            listed += 1
            guard entry.type == .file else { continue }
            members += 1
            guard members <= maximumMembers else {
                throw MOBIError.damaged("the set's archive lists more than \(maximumMembers) files")
            }
            let name = (entry.path as NSString).lastPathComponent.lowercased()
            // A voucher is the key envelope of a protected book.
            if KFXSignature.isVoucherName(name) { return .protected }
            if name.hasSuffix(".kdf") { isKindleCreate = true }
            // Every member is checked for the protected mark, not only the
            // main file: a set holds several containers.
            switch KFXSignature.kind(ofPrefix: firstBytes(of: entry, in: archive)) {
            case .protected: return .protected
            case .container: holdsContainer = true
            case .zip, .other: break
            }
        }
        // A Kindle set has no password scan, which finds a file past the count.
        try ArchiveListing.refuseShortListing(holding: listed, of: archive, lookingPastCount: true) { _, _ in
            MOBIError.damaged("a file in the set's archive could not be read")
        }
        if isKindleCreate { return .kindleCreate }
        return holdsContainer ? .containers : .other
    }

    /// The most containers a set may hold.
    package static let maximumContainers = 64
    /// The most bytes a set's containers may hold, all together.
    package static let maximumTotalBytes: Int64 = 4 * DocumentByteLimit.standard

    /// The containers of the set in the archive at `url`: every member that
    /// begins with the container's signature, in the archive's order. A member
    /// is read within the limit for one document and the containers together
    /// within `maximumTotalBytes`, by the sizes read, not the sizes declared,
    /// so an archive that lies about them is stopped at the first byte past.
    /// Members that are not containers (a voucher is checked first, in
    /// `kind(ofArchiveAt:)`) are not opened.
    /// - Throws: `MOBIError.damaged` for an archive that does not open, holds
    ///   too many containers, or holds a member larger than it records;
    ///   `DocumentTooLargeError` for a member or a set past the limits; what
    ///   `KFXContainer.init(bytes:)` throws for a member that is not a sound container.
    package static func containers(inArchiveAt url: URL, totalLimit: Int64 = KFXPackage.maximumTotalBytes) throws -> [KFXContainer] {
        var containers: [KFXContainer] = []
        try visitContainers(in: url, totalLimit: totalLimit) { _, container in containers.append(container) }
        return containers
    }

    /// Visit one member at a time. A picture index keeps only the
    /// member name and ranges, so the preceding member can be released.
    static func visitContainers(
        in url: URL, totalLimit: Int64 = maximumTotalBytes, visit: (String, KFXContainer) throws -> Void
    ) throws {
        let archive = try openArchive(at: url)
        var count = 0
        var total: Int64 = 0
        for entry in archive.entries where entry.type == .file {
            guard KFXSignature.kind(ofPrefix: firstBytes(of: entry, in: archive)) == .container else { continue }
            guard count < maximumContainers else {
                throw MOBIError.damaged("the set holds more than \(maximumContainers) containers")
            }
            let bytes: Data
            do {
                let read = try ArchiveEntryReader.read(entry, in: archive, holdingToDeclaredSize: true)
                // The archive's own checksum: a damaged member is damage, not wrong words.
                guard entry.matches(read.checksum) else { throw MOBIError.damaged("a file in the set does not match its checksum") }
                bytes = read.data
            } catch let overflow as ArchiveEntryOverflow {
                switch overflow {
                case .pastLimit(_, let limit): throw DocumentTooLargeError(limit: limit)
                case .pastDeclaredSize: throw MOBIError.damaged("a file in the set holds more than its archive records")
                }
            } catch let error as MOBIError {
                throw error
            } catch {
                // ZIPFoundation's own errors are no sentence for a listener.
                throw MOBIError.damaged("a file in the set does not inflate")
            }
            total += Int64(bytes.count)
            guard total <= totalLimit else { throw DocumentTooLargeError(limit: totalLimit) }
            count += 1
            try visit(entry.path, KFXContainer(bytes: [UInt8](bytes)))
        }
    }

    /// The set's archive at `url`, opened for reading.
    /// - Throws: `MOBIError.damaged` for a file that does not open, and
    ///   what stops a RAR or 7z archive's stand-in
    ///   (`UnlockedSources.openArchive(at:orThrow:)`).
    private static func openArchive(at url: URL) throws -> Archive {
        try UnlockedSources.openArchive(at: url) { _ in MOBIError.damaged("the set's archive does not open") }
    }

    /// Up to `KFXSignature.prefixLength` bytes from the start of `entry`.
    /// ZIPFoundation hands the data over in chunks; the first one is enough,
    /// so the extraction is stopped there and nothing more is inflated.
    private static func firstBytes(of entry: ArchiveEntry, in archive: Archive) -> [UInt8] {
        // A size past an Int64 trapped ZIPFoundation 0.9.20's read (B61),
        // and 0.9.21 refuses it (B65): such an entry is no container, as
        // one that does not inflate is not.
        guard !entry.recordsSizePastInt64 else { return [] }
        var head: [UInt8] = []
        _ = try? archive.extract(entry.entry, bufferSize: 1_024, skipCRC32: true) { chunk in
            head.append(contentsOf: chunk.prefix(KFXSignature.prefixLength - head.count))
            if head.count >= KFXSignature.prefixLength { throw EnoughBytes() }
        }
        return head
    }
}
