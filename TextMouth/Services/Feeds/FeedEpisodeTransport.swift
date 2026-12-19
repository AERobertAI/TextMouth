import CryptoKit
import Foundation
import TextMouthFeeds

// MARK: - Naming a Transfer (FR53, phase F3)

/// Which item's file a transfer brings: its feed and its identity there.
struct FeedTransferKey: Hashable, Sendable {
    /// The feed.
    let feedID: UUID
    /// The item's identity in the feed.
    let itemID: FeedItem.ID

    /// The start of every file name kept for this item's transfer: its feed's
    /// ID and a digest of its identity, which can hold any character. The
    /// resume data of a download stopped partway is named so
    /// (`FeedDownloadManager.resumeDataFile(for:of:)`), and so is a file that
    /// arrived while nobody waited for it (`FeedTransferArrivals`).
    var fileStem: String {
        let digest = SHA256.hash(data: Data(itemID.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(feedID.uuidString)-\(digest)"
    }
}

/// The name a transfer carries through the system (`URLSessionTask.taskDescription`),
/// so the item it belongs to is found again after the app was suspended,
/// ended by the system, or launched anew: its item, and who asked for it.
struct FeedTransferName: Codable, Hashable, Sendable {
    /// The feed.
    let feedID: UUID
    /// The item's identity in the feed.
    let itemID: FeedItem.ID
    /// Who asked for the download, which a download asked for again after a
    /// launch keeps.
    let origin: FeedDownloadOrigin

    /// A name for the item `itemID` of the feed `feedID`, asked for by `origin`.
    init(feedID: UUID, itemID: FeedItem.ID, origin: FeedDownloadOrigin) {
        self.feedID = feedID
        self.itemID = itemID
        self.origin = origin
    }

    /// The name a task's description holds, or nil for a description that
    /// holds none, as that of a task this app did not name.
    init?(taskDescription: String?) {
        guard let data = taskDescription?.data(using: .utf8),
              let name = try? JSONDecoder().decode(FeedTransferName.self, from: data) else { return nil }
        self = name
    }

    /// The name as a task's description: a small JSON object, with its keys
    /// in order so the same name is always the same text.
    var taskDescription: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // A name holds only strings, which always encode.
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The item the name is of.
    var key: FeedTransferKey {
        FeedTransferKey(feedID: feedID, itemID: itemID)
    }

    /// Whether nobody asked for the download: the newest-N rule's, which
    /// stays off networks with data limits (`FeedNetwork.request(for:discretionary:)`),
    /// cellular data among them.
    var isDiscretionary: Bool { origin == .window }
}

/// One episode's file to bring: its name, and the address it is at.
struct FeedTransferTicket: Equatable, Sendable {
    /// Whose file, and who asked.
    let name: FeedTransferName
    /// The file's address.
    let url: URL

    /// The item the ticket is for.
    var key: FeedTransferKey { name.key }

    /// Whether nobody asked for the download (`FeedTransferName.isDiscretionary`).
    var isDiscretionary: Bool { name.isDiscretionary }
}

// MARK: - Bringing an Episode's File

/// How an episode's file reaches this device when it does not come through
/// the feed network's own download session (FR53, phase F3): on the iPhone,
/// through one background `URLSession`, whose transfers go on while the app
/// is suspended (`FeedBackgroundTransfers`). The Mac has none, and downloads
/// as it always has (`FeedNetwork.download`).
///
/// The download manager still downloads one item at a time, in the order
/// asked; the transport may bring the files of the items waiting behind it
/// early (`keep(_:)`), so that they travel together while the app is
/// suspended, and hands each over as the manager reaches it.
@MainActor
protocol FeedEpisodeTransport: AnyObject {
    /// Begins: transfers that outlived the app's last run are found again,
    /// and `adopt` is told the names of those nobody waits for, now and
    /// whenever one ends unasked, so the manager asks for their items again.
    func activate(adopting adopt: @escaping @MainActor ([FeedTransferName]) -> Void)

    /// Brings the file of `ticket` to `destination`, going on from
    /// `resumeData` where an earlier transfer stopped, and returns it once
    /// it is there. A transfer of the item already under way, or a file of
    /// it already arrived, is the one handed over. `progress` hears the
    /// bytes written and expected. Cancelling the task that awaits this
    /// stops the transfer and forgets what it brought.
    /// - Throws: `FeedTransferFailure`.
    func download(
        _ ticket: FeedTransferTicket,
        resumingFrom resumeData: Data?,
        to destination: URL,
        progress: @escaping @Sendable (_ written: Int64, _ expected: Int64) -> Void
    ) async throws -> FeedDownloadedFile

    /// Says which episodes' files are wanted now, in the manager's order: the
    /// transport may start the first of them early, and stops and forgets
    /// every transfer and arrived file of an item no longer among them.
    func keep(_ tickets: [FeedTransferTicket])

    /// Says the manager has finished with the file `download` returned for
    /// `key`: its book is in the library, or its download failed. The system
    /// is told the app has handled what it woke it for once nothing more is
    /// being imported (`FeedBackgroundEvents`).
    func settled(_ key: FeedTransferKey)

    /// Says the resume data at `file` is about to be removed for good, as
    /// Cancel removes it (FR14), so the session that made it may remove the
    /// partial file it names, which that session keeps where the app does
    /// not (`FeedPartialDownloads` removes the app's own session's).
    func releasePartialFile(ofResumeDataAt file: URL)
}

// MARK: - Which Session Downloads Episodes

/// Where the app's episode downloads run (FR53, phase F3), decided where the
/// app's network is made (`FeedNetwork.app`).
enum FeedEpisodeTransportChoice: Equatable, Sendable {
    /// The feed network's own session, in the app: the Mac's, and a test's,
    /// whose stub server only such a session can reach.
    case networkSession
    /// One background session of the system's, which goes on while the app
    /// is suspended: the iPhone's.
    case backgroundSession

    /// The choice for an app on an iPhone or not (`isPhone`), in a process
    /// hosting tests or not (`isHostedTest`), and driven by an interface
    /// test in its sandbox or not (`isInterfaceTest`).
    ///
    /// A background session carries only real HTTP and HTTPS: no test's stub
    /// protocol can answer it. So a process hosting tests, and an iPhone app
    /// an interface test drives, whose feeds come from a stand-in server,
    /// keep the network's own session, whose refusal or stub answers them.
    static func choice(isPhone: Bool, isHostedTest: Bool, isInterfaceTest: Bool) -> FeedEpisodeTransportChoice {
        isPhone && !isHostedTest && !isInterfaceTest ? .backgroundSession : .networkSession
    }
}
