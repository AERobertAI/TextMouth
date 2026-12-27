import Foundation
import TextMouthBase
import TextMouthExport

// MARK: - Share or Save to a Folder

/// What the Export screen does with the files it makes (FR72): offers them to the
/// system's share sheet, the default, or saves them into a folder the person chose.
/// Both go through the same export; only the folder the files are written to
/// differs (`BookExportStaging` for a share).
enum BookExportMode: String, CaseIterable, Identifiable, Sendable {
    /// The files go to a folder of the app's own, and then to the share sheet.
    case share
    /// The files go into the folder the person chose.
    case saveToFolder

    var id: String { rawValue }

    /// The words the screen's choice reads this case as, which VoiceOver speaks as the choice's value.
    var name: String {
        switch self {
        case .share: return BookExportWording.modeShare
        case .saveToFolder: return BookExportWording.modeSave
        }
    }
}

extension BookExportPreferences {
    /// The choice the Export screen remembers between exports, on both platforms; Share until one is made.
    static let mode = StoredPreference<BookExportMode>(
        key: "exportMode",
        read: { store, key in store.string(forKey: key).flatMap(BookExportMode.init(rawValue:)) ?? .share },
        write: { value, store, key in store.set(value.rawValue, forKey: key) }
    )
}

// MARK: - The Folder a Share Is Written To

/// The temporary folders an export for sharing is written to: one fresh folder
/// for each export, under a root of the app's own, so that nothing the person
/// chose is touched, and removed once the share sheet is done.
struct BookExportStaging: Sendable {
    /// The folder holding every export's own folder.
    let root: URL

    /// The root inside the app's temporary folder, which the system clears too.
    static let live = BookExportStaging(
        root: FileManager.default.temporaryDirectory.appendingPathComponent("TextMouthExportShare", isDirectory: true)
    )

    /// Makes a new, empty folder for one export, after sweeping the ones older than a day that an earlier run left.
    /// Refuses a root that is a symbolic link, which could lead the export's files, and their removal, anywhere.
    func makeFolder(now: Date = Date()) throws -> URL {
        removeStaleFolders(now: now)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard !rootIsLink else { throw CocoaError(.fileWriteNoPermission) }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Removes one export's folder with what it holds; a folder already gone is no error.
    func clear(_ folder: URL) {
        // Only a folder made here is ever removed: named by a UUID, directly under a root that is no link.
        guard folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
              Self.isStagingName(folder.lastPathComponent), !rootIsLink else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Removes the folders under the root that were last changed more than `age` ago, which a share sheet never outlasts.
    /// Only folders named as `makeFolder` names them, and never through a root that is a link.
    func removeStaleFolders(olderThan age: TimeInterval = 24 * 60 * 60, now: Date = Date()) {
        guard !rootIsLink, let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where Self.isStagingName(name) {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard let changed = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(changed) > age else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Whether `name` is one `makeFolder` gives a folder: a UUID.
    private static func isStagingName(_ name: String) -> Bool {
        UUID(uuidString: name) != nil
    }

    /// Whether the root is a symbolic link. Its attributes are its own, not those of what it points to.
    private var rootIsLink: Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: root.path)
        return (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}

/// What lets an Export screen offer Share: where it remembers the choice and where it stages the files. A model
/// made without one offers only Save to a Folder, as every model did before FR72.
struct BookExportSharing {
    /// Where the choice is remembered.
    let preferences: UserDefaults
    /// Where the files are written for a share.
    let staging: BookExportStaging
    /// A choice for this screen only. Otherwise use the one the listener saved.
    var initialMode: BookExportMode?

    /// The running app's: its preferences and its temporary folder.
    static var live: BookExportSharing {
        BookExportSharing(preferences: TextMouthRuntime.current.preferences, staging: .live)
    }

    /// Whether the share sheet opens after an export: the choice is Share, at least one file was written, and the
    /// screen it opens from is still open.
    static func shouldOpenShareSheet(mode: BookExportMode, exportedCount: Int, screenIsOpen: Bool) -> Bool {
        mode == .share && exportedCount > 0 && screenIsOpen
    }
}
