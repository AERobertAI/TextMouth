import Foundation
import TextMouthBase

// MARK: - The Status Line (FR43, section 7)

/// The Sync section's status line, in the order of section 7: the first state
/// that holds is the one spoken. One function for the Mac and the iPhone, so
/// both say the same words (R9); the device in a sentence is a parameter.
enum SyncStatusLine {
    /// The first state of `status` that holds, in words.
    ///
    /// - Parameters:
    ///   - status: What the center knows now.
    ///   - isPhone: Whether this device is an iPhone, for "this iPhone" and "this Mac".
    ///   - outcome: For the answer to Sync Now, say what stopped it, even while the run is finishing.
    ///   - time: Writes a time of day ("9:41 AM"); a test gives its own, so that no time zone changes it.
    static func text(for status: SyncStatus, isPhone: Bool, outcome: Bool = false, time: (Date) -> String = timeOfDay) -> String {
        let device = SyncWording.thisDevice(isPhone: isPhone)
        guard status.isOn else { return SyncWording.statusOff }
        if status.isSyncing && !outcome { return SyncWording.statusSyncing }
        switch status.problem {
        case .offline:
            return SyncWording.statusOffline(changes: status.pendingChanges, device: device)
        case .folderMissing:
            return SyncWording.statusFolderMissing(device: device)
        case .outOfSpace:
            let waiting = max(0, (status.booksToBackUp ?? 0) - (status.booksBackedUp ?? 0))
            return SyncWording.statusOutOfSpace(changes: status.pendingChanges, books: waiting, device: device)
        case .laterVersion:
            return SyncWording.statusLaterVersion
        case .notASyncFolder:
            return SyncWording.notASyncFolder
        case .anotherStore:
            return SyncWording.anotherStore
        case .notInICloudDrive:
            return SyncWording.notInICloudDrive
        case .libraryNotLocal:
            return SyncWording.libraryNotLocal(isPhone: isPhone)
        case .cannotOpen:
            return SyncWording.cannotOpen(device: device)
        case .deviceFull:
            return ImportFailure.outOfSpaceDescription
        case .notDownloaded, .exists, .damaged, .folderBusy, nil:
            break
        }
        // If this attempt failed, telling the listener to choose Sync Now again would hide why the
        // confirmation didn't go through. The settings still show the count that needs an answer.
        if !outcome || status.problem == nil {
            if status.heldRemovals > 0 || status.heldFeedRemovals > 0 {
                return SyncWording.heldRemovals(books: status.heldRemovals, feeds: status.heldFeedRemovals, device: device)
            }
            if status.isOffline { return SyncWording.statusOffline(changes: status.pendingChanges, device: device) }
            if status.pendingChanges > 0 { return SyncWording.statusUploading(changes: status.pendingChanges) }
        }
        if case .notDownloaded? = status.problem { return SyncWording.statusNotDownloaded }
        if status.problem == .folderBusy { return SyncWording.folderBusy }
        guard let last = status.lastSynced else { return SyncWording.statusSyncing }
        return SyncWording.statusUpToDate(at: time(last))
    }

    /// The lines that follow the status line as they apply: when each other device was last
    /// heard from, how far the backup is, what this device's choice of books left undone, which
    /// books or places have yet to go up, and what doesn't sync because this version can't read it.
    static func detailLines(for status: SyncStatus, time: (Date) -> String = timeOfDay, isPhone: Bool = ThisDevice.isPhone) -> [String] {
        var lines = status.lastHeard.sortedStably { $0.key < $1.key }.map { SyncWording.lastHeard(from: $0.key, at: time($0.value)) }
        if let done = status.booksBackedUp, let total = status.booksToBackUp, done < total {
            lines.append(SyncWording.backingUp(done: done, total: total))
        }
        // What a device's own choice of books leaves undone (FR45), said where a person reads the status.
        let device = SyncWording.thisDevice(isPhone: isPhone)
        if status.removalsWaiting > 0 { lines.append(SyncWording.removalsWaiting(books: status.removalsWaiting, device: device)) }
        let shortOfRoom = status.booksShortOfRoom + status.updatesShortOfRoom
        if shortOfRoom > 0 { lines.append(SyncWording.shortOfRoom(books: shortOfRoom, device: device)) }
        if !status.booksNotCopied.isEmpty { lines.append(SyncWording.notCopied(status.booksNotCopied)) }
        if !status.booksEmptied.isEmpty { lines.append(SyncWording.emptied(status.booksEmptied)) }
        if !status.booksAwaitingUpload.isEmpty {
            lines.append(SyncWording.placesWaiting(of: status.booksAwaitingUpload, device: device))
        }
        if status.unreadable.readingList { lines.append(SyncWording.unreadableReadingList) }
        if status.unreadable.others { lines.append(SyncWording.unreadableChoices) }
        return lines
    }

    /// A date as a time of day, as the interface's language writes one: "9:41 AM", "09:41" in Germany.
    static func timeOfDay(_ date: Date) -> String {
        date.interfaceFormatted(date: .omitted, time: .shortened)
    }
}
