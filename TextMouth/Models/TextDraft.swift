import Foundation
import TextMouthBase

extension MachineLocalPaths {
    /// Like Recordings, outside the data directory even when the library
    /// lives on a removable volume. No book scan or sync walks this folder.
    static var textDrafts: URL {
        root.appendingPathComponent("Text Drafts", isDirectory: true) // l10n: no (private folder)
    }
}

/// A snapshot of one editor, including the destination chosen before it
/// opened. Never use a title as a file name or send the snapshot to a log.
struct TextDraft: Codable, Equatable, Sendable {
    var version = 1
    var id = UUID()
    var modified = Date()
    var title: String
    var author: String
    var text: String
    var folderPath: String
    var addsToReadingList: Bool

    /// Never recreate a deleted folder or trust a path from a draft file.
    /// The editor shows the actual destination, including this fallback.
    func restored(in folders: [BookFolder]) -> TextDraft {
        var copy = self
        if !folders.contains(where: { $0.fullPath == folderPath }) {
            copy.folderPath = ""
        }
        return copy
    }
}

/// All operations share one FIFO. An older write can never overtake Cancel
/// or the removal following an index commit, even for a book-length paste.
final class TextDraftStore: Sendable {
    static let shared = TextDraftStore(folder: MachineLocalPaths.textDrafts)
    let folder: URL
    private let queue = DispatchQueue(label: "com.textmouth.text-drafts", qos: .userInitiated) // l10n: no (queue name)

    /// Tests supply an empty folder of their own.
    init(folder: URL) {
        self.folder = folder
    }

    /// The ID is the only part of the snapshot used as a path component.
    func file(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("draft")
    }

    /// Encode and replace atomically off the main thread. Leave any older
    /// snapshot intact on a full disk. Report errors only to the editor.
    func write(_ draft: TextDraft, completed: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async { [self] in
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
                )
                try JSONEncoder().encode(draft).write(to: file(draft.id), options: .atomic)
                DispatchQueue.main.async { completed(nil) }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { completed(message) }
            }
        }
    }

    /// Only an explicit Cancel or an indexed book retires a draft.
    func remove(_ id: UUID) {
        queue.async { [self] in
            try? FileManager.default.removeItem(at: file(id))
        }
    }

    /// Wait for work already dispatched, without doing the encoding on
    /// the caller's thread. Only termination and tests need this barrier.
    func drain() {
        queue.sync {}
    }

    /// The phone's background hold lasts through pending writes and deletes.
    func whenIdle(_ done: @escaping @MainActor @Sendable () -> Void) {
        queue.async { DispatchQueue.main.async(execute: done) }
    }

    /// Read only this version's own regular files. Unknown versions,
    /// damaged files and mismatched IDs stay untouched for a later app.
    func recover() async -> [TextDraft] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let files = (try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                )) ?? []
                let drafts = files.compactMap { url -> TextDraft? in
                    guard url.pathExtension == "draft",
                          let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                          info.isRegularFile == true, info.isSymbolicLink != true,
                          let bytes = try? Data(contentsOf: url),
                          let draft = try? JSONDecoder().decode(TextDraft.self, from: bytes),
                          draft.version == 1, file(draft.id).lastPathComponent == url.lastPathComponent else { return nil }
                    return draft
                }
                continuation.resume(returning: drafts.sorted {
                    $0.modified == $1.modified ? $0.id.uuidString < $1.id.uuidString : $0.modified > $1.modified
                })
            }
        }
    }
}
