import Foundation
import TextMouthBase

/// What a package held at one moment, by which a later look tells whether anything in it has changed: each item by its path
/// from the package, with which file it is, when it last changed in any way, and how large it is. A write that puts the old
/// modification date back shows too, and so does a new file under a familiar name.
struct PackageStamps: Equatable {
    /// One item.
    private struct Stamp: Equatable {
        let file: FileIdentity
        let changed: Int64
        let size: Int64
    }

    private var stamps: [String: Stamp] = [:]

    /// The items' paths, such as "/audio/manifest.json". The package's own is empty.
    var paths: Set<String> { Set(stamps.keys) }

    /// Looks at `package` and at every item in it, hidden ones too. It follows no link.
    /// - Parameter check: Is shown each item first, and throws to refuse the package.
    init(of package: URL, checking check: (URL, stat) throws -> Void = { _, _ in }) throws {
        var pending = [(package, "")]
        while let (url, path) = pending.popLast() {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw POSIXError(errno: errno) }
            try check(url, info)
            if info.st_mode & S_IFMT == S_IFDIR {
                let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                pending += items.map { ($0, path + "/" + $0.lastPathComponent) }
            }
            // Renaming the package changes its own time. Every item inside
            // must still match under its relative name.
            let changed = path.isEmpty ? 0 : FileStamp.nanoseconds(since1970: info.st_ctimespec)
            stamps[path] = Stamp(file: FileIdentity(info), changed: changed, size: Int64(info.st_size))
        }
    }

    /// These stamps without the item at `path`, for a look that doesn't mind what becomes of it.
    func leavingOut(_ path: String) -> PackageStamps {
        var rest = self
        rest.stamps[path] = nil
        return rest
    }
}
