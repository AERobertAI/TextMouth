import Foundation
import XCTest
@testable import TextMouth
import TextMouthParsers

extension SyncActivity {
    /// Puts sync's flags back to those of a device that never had sync on and has heard nothing of its network. The whole
    /// app shares them, so a class that makes sync centers ends each test with this: a center left on in one leaves sync on
    /// for every class after it.
    static func reset() {
        set(false)
        setPath(nil)
        setWasAsked(false)
        setUsesAnyConnection(false)
    }
}

/// A stand-in for iCloud Drive's sync folder (FR43, section 11): a real
/// folder in the test's sandbox, with the cloud's behaviours put in the
/// test's hands. Offline, an upload held, failed, or unreported, a file
/// that has not downloaded, one deleted "in the cloud", and the folder
/// lost. No test touches the user's drive or library.
///
/// `@unchecked Sendable`: every mutable property is read and changed only
/// under `lock`; `root` and `fileManager` are constants.
final class SyncTestDrive: SyncFolderAccess, @unchecked Sendable {
    /// What an upload of a file reports.
    enum Upload {
        case uploaded, uploading, failed(SyncProblem), notReported
    }

    /// The sandbox folder standing for the sync folder.
    let root: URL
    /// Guards the mutable state below.
    private let lock = NSLock()
    private var offline = false
    private var folderLost = false
    private var uploadPolicy: Upload = .uploaded
    private var uploadByName: [String: Upload] = [:]
    private var notDownloaded: Set<String> = []
    private var arrivesWhenRead = false
    private var listedSizes: [String: Int64?] = [:]
    private var busy: Set<String> = []
    private var copies: [String] = []
    private var copiedFromRoot: [String] = []
    private var failCopiesAfter: Int?
    private var copyFailure: any Error = SyncProblem.outOfSpace
    private var limits: [Duration] = []
    private var reads: [String] = []
    private var listingHooks: [String: @Sendable () -> Void] = [:]
    private var readHooks: [String: @MainActor @Sendable () async -> Void] = [:]
    private var sweeps: [String: TimeInterval] = [:]

    /// A drive whose folder is `root`.
    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: The test's controls

    /// Whether the network is gone: reads of files not downloaded fail at once.
    func setOffline(_ value: Bool) { locked { offline = value } }
    /// Whether the folder is lost: `withFolder` fails.
    func setFolderLost(_ value: Bool) { locked { folderLost = value } }
    /// What every upload reports, unless a file has its own.
    func setUpload(_ value: Upload) { locked { uploadPolicy = value } }
    /// What the upload of the file named `name` reports.
    func setUpload(_ value: Upload, forName name: String) { locked { uploadByName[name] = value } }
    /// Marks the file named `name` as in the cloud only.
    func setNotDownloaded(_ name: String, _ value: Bool = true) {
        locked { if value { notDownloaded.insert(name) } else { notDownloaded.remove(name) } }
    }
    /// Whether a file in the cloud arrives as it is read, as with a network it does, or its download stalls.
    func setArrivesWhenRead(_ value: Bool) { locked { arrivesWhenRead = value } }
    /// Has a listing give the file named `name` the size `size`: one behind the file's, or none, as for a file's stand-in.
    func setListedSize(_ size: Int64?, of name: String) { locked { listedSizes[name] = .some(size) } }
    /// Marks the file named `name` as held busy: a read of it is `.folderBusy`, as a coordination that runs out of
    /// time is (B54).
    func setBusy(_ name: String, _ value: Bool = true) {
        locked { if value { busy.insert(name) } else { busy.remove(name) } }
    }
    /// Lets `count` more copies work, then fails the next with `error` (a crash or a full drive, or an error of the
    /// system's).
    func failCopies(after count: Int?, with error: any Error = SyncProblem.outOfSpace) {
        locked { (failCopiesAfter, copyFailure) = (count, error) }
    }
    /// Runs `body` once, at the next listing of the folder named `name`. A backup lists a book's folder between its
    /// look at the package and its copy of the files, so a test can change the package there.
    func atNextListing(of name: String, _ body: @escaping @Sendable () -> Void) { locked { listingHooks[name] = body } }
    /// Keeps the next read of this file waiting while the test acts, without holding the drive's lock.
    func atNextRead(of name: String, _ body: @escaping @MainActor @Sendable () async -> Void) {
        locked { readHooks[name] = body }
    }
    /// The limit of every read made, so a test shows every wait was bounded.
    var readLimits: [Duration] { locked { limits } }
    /// The name of the file of every read tried, in order.
    var readNames: [String] { locked { reads } }
    /// The paths of the files copied in, from the drive's folder (`Devices/<id>/<name>`): two devices write files of
    /// the same name (each numbers its own seqs), so only a path tells a file sent twice from two devices' files.
    var copiedPaths: [String] { locked { copiedFromRoot } }
    /// The names of the files copied in, in order, for "nothing went twice".
    var copiedNames: [String] { locked { copies } }

    /// The folders swept of half-made files, by name, each with how old, in seconds, such a file had to be.
    var sweptFolders: [String: TimeInterval] { locked { sweeps } }

    /// Runs `body` under the lock.
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: SyncFolderAccess

    func withFolder<T: Sendable>(_ body: @Sendable (URL) async throws -> T) async throws -> T {
        if locked({ folderLost }) { throw SyncProblem.folderMissing }
        return try await body(root)
    }

    func list(_ folder: URL) throws -> [SyncFolderItem] {
        locked { listingHooks.removeValue(forKey: folder.lastPathComponent) }?()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return locked {
            names.sorted().map { name in
                let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int64) ?? nil
                return SyncFolderItem(name: name, size: listedSizes[name] ?? size, isOnThisDevice: !notDownloaded.contains(name))
            }
        }
    }

    func read(_ file: URL, within limit: Duration) async throws -> Data {
        locked { limits.append(limit); reads.append(file.lastPathComponent) }
        if let hook = locked({ readHooks.removeValue(forKey: file.lastPathComponent) }) { await hook() }
        if locked({ busy.contains(file.lastPathComponent) }) { throw SyncProblem.folderBusy }
        locked { if arrivesWhenRead { notDownloaded.remove(file.lastPathComponent) } }
        let state = locked { (offline: offline, away: notDownloaded.contains(file.lastPathComponent)) }
        if state.away {
            throw state.offline ? SyncProblem.offline : SyncProblem.notDownloaded(device: file.deletingLastPathComponent().lastPathComponent)
        }
        return try Data(contentsOf: file)
    }

    func write(_ data: Data, to file: URL, replacing: Bool) throws {
        if !replacing, FileManager.default.fileExists(atPath: file.path) { throw SyncProblem.exists }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    func copyIn(_ local: URL, to file: URL, replacing: Bool) throws {
        let isThere = FileManager.default.fileExists(atPath: file.path)
        if isThere, !replacing { throw SyncProblem.exists }
        let refused = locked { () -> Bool in
            if let left = failCopiesAfter {
                if left == 0 { return true }
                failCopiesAfter = left - 1
            }
            return false
        }
        if refused { throw locked { copyFailure } }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if isThere { try FileManager.default.removeItem(at: file) }
        try FileManager.default.copyItem(at: local, to: file)
        let relative = file.path.hasPrefix(root.path + "/") ? String(file.path.dropFirst(root.path.count + 1)) : file.path
        locked {
            copies.append(file.lastPathComponent)
            copiedFromRoot.append(relative)
        }
    }

    func uploadState(of file: URL) -> SyncUploadState {
        let upload = locked { uploadByName[file.lastPathComponent] ?? uploadPolicy }
        switch upload {
        case .uploaded: return .uploaded
        case .uploading: return .uploading
        case .failed(let problem): return .failed(problem)
        case .notReported: return .notReported
        }
    }

    func evictLocalCopy(of file: URL) throws {
        locked { _ = notDownloaded.insert(file.lastPathComponent) }
    }

    func sweepPartialFiles(in folder: URL, olderThan age: TimeInterval) {
        locked { sweeps[folder.lastPathComponent] = age }
    }
}

/// What a power cut can leave of a book's file whose bytes had not all reached the disk (B174).
enum PowerCut: CaseIterable {
    /// Nothing at all, or only zeros.
    case emptied, zeros
    /// The beginning, up to the end of a block; or the whole length, with zeros in the place of some blocks.
    case cutShort, zeroTail, zeroBlock

    /// The cuts that leave nothing, and those that leave something.
    static let toNothing: [PowerCut] = [.emptied, .zeros], toAPart: [PowerCut] = [.cutShort, .zeroTail, .zeroBlock]

    /// The file before the cut: three blocks and part of a fourth, none of them only zeros.
    static let whole = Data((0..<14_000).map { UInt8(truncatingIfNeeded: $0 * 31 + $0 / 256) })

    /// What is left of `whole`.
    var left: Data {
        let whole = Self.whole
        switch self {
        case .emptied: return Data()
        case .zeros: return Data(count: whole.count)
        case .cutShort: return whole.prefix(8_192)
        case .zeroTail: return whole.prefix(8_192) + Data(count: whole.count - 8_192)
        case .zeroBlock: return whole.prefix(4_096) + Data(count: 4_096) + whole.dropFirst(8_192)
        }
    }

    /// Leaves that of the file at `url`, dated a little before the file was whole.
    func strike(_ url: URL) throws {
        let whole = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        try left.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: whole.addingTimeInterval(-10)], ofItemAtPath: url.path)
    }
}

/// Deletes the files at `paths` of `package` as TextMouth's own commands do, which note it (B203). When `other` is given,
/// the file there took their place.
func deleteInTextMouth(_ paths: [String], replacedBy other: String = "", in package: URL) throws {
    for path in paths { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }
    StoreFetch.noteDeleted(paths, replacedBy: other, in: package)
}

/// Hands `pointer`, the replaced copy's, on to the new copy at `package`, whose files are there, as Replace Existing does.
func handOn(_ pointer: StorePointer?, to package: URL) throws {
    try StoreFetch.carryPointer(pointer, to: package)
    StoreFetch.noteDeleted(pointer?.files.map(\.path) ?? [], in: package)
}

/// The texts of the files kept beside the book in `package` when another device's version took their place, sorted.
func keptFiles(in package: URL) throws -> [String] {
    try keptFileNames(in: package).map { try String(contentsOf: package.appendingPathComponent($0), encoding: .utf8) }.sorted()
}

/// The names of those files.
func keptFileNames(in package: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: package.path).filter(PackageFileNames.isKeptDownload)
}

/// The library's cloud commands over a stand-in drive that holds a copy of some books. Their Remove Download is the app's
/// own to the end (`StoreRemoval`): it proves the copy, asks the library last (`FreeingCheck`), and only then deletes.
@MainActor
struct BackedUpBooks {
    /// The commands, for a library to be given.
    let commands: LibraryCloudCommands
    /// What the commands know of each book's files, with sync on.
    let states = BookCloudStates()
    /// The books a person freed, kept in a sandbox.
    let freed: BooksFreedOnPurpose

    /// Backs up `packages`, each the package of the book with its ID, for `test`, whose sandboxes `label` names.
    init(_ test: XCTestCase, label: String, packages: [UUID: URL]) throws {
        let drive = SyncTestDrive(root: try test.makeSandboxDirectory("\(label) sync folder"))
        let folder = SyncFolder(root: drive.root, access: drive)
        let staging = try test.makeSandboxDirectory("\(label) sync staging")
        let storeID = UUID()
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
        for (bookID, package) in packages { _ = try backup.back(up: package, bookID: bookID) }
        let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true }, remover: { package, allowed in
            let removal = StoreRemoval(folder: folder, storeID: storeID, staging: staging, finalCheck: FreeingCheck.current)
            _ = try await removal.removeDownload(of: package.url, bookID: package.bookID, mayDownload: allowed)
        })
        let freed = BooksFreedOnPurpose(store: test.makeSandboxedPreferences("\(label) sync removals"))
        self.freed = freed
        states.setSyncIsOn(true)
        commands = LibraryCloudCommands(
            states: states, kept: KeptBooks(file: nil), storage: { storage }, refreshAfterRemoval: {},
            booksChoice: { .openedOrKept }, pathIsCostly: { false }, freedOnPurpose: { freed }
        )
    }
}
