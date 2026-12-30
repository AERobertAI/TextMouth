import Foundation
import TextMouthBase

/// A library and its rows keep this identity even in a copy waiting on a queue.
/// Only the listener's home follows the data directory when it moves.
final class LibraryHome: Sendable, Equatable {
    static let shared = LibraryHome()
    let directory: URL?
    let package: URL?

    /// Only temporary() may supply a directory.
    private init(directory: URL? = nil) {
        self.directory = directory
        package = directory?.appendingPathComponent("Book.tmb", isDirectory: true)
    }

    /// Two private readers never share a writer.
    static func == (lhs: LibraryHome, rhs: LibraryHome) -> Bool { lhs === rhs }

    /// Reject the call before it can displace a pending save. Log no titles or paths.
    static func acceptsSharedWrite(_ allowed: Bool, from caller: StaticString = #function) -> Bool {
        guard !allowed else { return true }
        let message = "Refused private data in the shared writer at \(caller)" // l10n: no (a log line)
        DiagnosticLog.event(.storage, message)
        #if DEBUG
        if !TextMouthRuntime.current.isHostedTest { assertionFailure(message) }
        #endif
        return false
    }

    /// Never put temporary text in a moved library, a redirected folder or a backup.
    /// A fresh URL checks the exclusion from disk before we make even the package.
    static func temporary(exclude: (URL) throws -> Void = excludeFromBackup) throws -> LibraryHome {
        let files = FileManager.default
        let parent = MachineLocalPaths.temporaryBooks
        let location = DataDirectoryLocation(parent)
        let user = DataDirectoryLocation(TextMouthRuntime.current.homeDirectory)
        guard location.real.path == user.relocating(parent.path, to: user.real),
              DataDirectoryOverlap(source: DataDirectoryLocation(TextMouthPaths.root), destination: location) == nil
        else { throw CocoaError(.fileWriteNoPermission) }

        let mode: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: mode)
        try checkOwner(of: parent)
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: mode)
        do {
            try checkOwner(of: directory)
            try exclude(directory)
            let fresh = URL(fileURLWithPath: directory.path, isDirectory: true)
            let status = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey, .volumeIsLocalKey])
            guard status.isExcludedFromBackup == true, status.volumeIsLocal == true,
                  !files.isUbiquitousItem(at: fresh) else { throw CocoaError(.fileWriteNoPermission) }
            let home = LibraryHome(directory: directory)
            if let package = home.package {
                try files.createDirectory(at: package, withIntermediateDirectories: false, attributes: mode)
            }
            return home
        } catch {
            // We own only this newly created, still empty folder.
            _ = rmdir(directory.path)
            throw error
        }
    }

    /// Protect all children, including files made later by the reader.
    private static func excludeFromBackup(_ directory: URL) throws {
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Creation attributes do not change an existing folder.
    private static func checkOwner(of directory: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? NSNumber == NSNumber(value: geteuid()),
              attributes[.posixPermissions] as? NSNumber == 0o700 else { throw CocoaError(.fileWriteNoPermission) }
    }

    /// A relocated source can supply its name, never a path outside our package.
    func sourcePath(_ path: String) -> String {
        guard let package else { return path }
        let name = (path as NSString).lastPathComponent
        guard !["", ".", "..", "/"].contains(name) else { return package.path }
        return package.appendingPathComponent(name).path
    }
}
