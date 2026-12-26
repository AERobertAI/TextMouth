import Foundation
import os
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - What a Transfer Brought (FR53, phase F3)

/// A file a transfer finished, kept in this device's folder of arrived
/// downloads until the download manager takes it for its item.
struct FeedArrivedFile: Equatable, Sendable {
    /// Whose file it is, and who asked for it.
    var name: FeedTransferName
    /// Where the file is kept.
    var file: URL
    /// The MIME type the server gave it.
    var mimeType: String?
    /// The address it came from, after any redirects.
    var finalURL: URL?
}

/// How a transfer ended.
enum FeedTransferResult: Equatable, Sendable {
    /// Its file arrived, and is kept.
    case arrived(FeedArrivedFile)
    /// It failed: why, the resume data a later transfer can go on from when
    /// the server allows, and whether the system ended it, as it ends every
    /// transfer when the person closes the app from the app switcher.
    case failed(FeedFetchError, resumeData: Data?, endedBySystem: Bool)
}

/// One transfer's end, as the session's delegate tells it to the main actor.
struct FeedTransferEnd: Equatable, Sendable {
    /// The task's identifier in its session.
    var taskIdentifier: Int
    /// The name the task carried, or nil for a task this app did not name.
    var name: FeedTransferName?
    /// How it ended.
    var result: FeedTransferResult
}

/// What the server answered a finished transfer with, as far as its file's
/// fate depends on it.
struct FeedTransferAnswer: Equatable, Sendable {
    /// The HTTP status, or 0 when the transfer ended with no HTTP answer.
    var status: Int
    /// The MIME type the server gave the file.
    var mimeType: String?
    /// The address first asked for.
    var originalURL: URL?
    /// The address the file came from, after any redirects.
    var finalURL: URL?
    /// When a 429's Retry-After says to ask again, if it said.
    var retryAfter: Date?
}

// MARK: - Files That Arrived

/// The files background transfers finished, kept in a folder of this
/// device's own until the download manager takes each for its item (FR53,
/// phase F3).
///
/// The system deletes a finished download's file as soon as its delegate's
/// method returns, so the delegate moves it here before it does, on the
/// session's own queue, under a name made from the item and the task, with a
/// small file beside it that says whose it is. A file that arrived while the
/// app was ended by the system is thus found again at the next launch
/// (`parked(in:)`), whatever became of the process that received it.
enum FeedTransferArrivals {
    /// What ends the name of an arrived file.
    static let fileSuffix = ".arrived"
    /// What ends the name of the file beside it that says whose it is.
    static let noteSuffix = ".arrived.json"

    /// What the note beside an arrived file holds.
    private struct Note: Codable {
        var name: FeedTransferName
        var mimeType: String?
        var finalURL: URL?
    }

    /// Why a transfer that finished with `answer` brought no file of its
    /// item's, or nil when it did: the server answered with an error, whose
    /// body is no episode; or a server beyond the listener's own network
    /// redirected the transfer to an address on it, which TextMouth never
    /// accepts (FR67).
    ///
    /// A background session follows every redirect by itself and never asks
    /// its delegate, so the redirect cannot be refused as it happens, as a
    /// session in the app refuses it (`FeedFetchError.refusingRedirect`). The
    /// check is made here on the final address instead, and the file is
    /// dropped. A background session carries only http and https, so a
    /// redirect to anything else never arrives at all.
    static func refusal(of answer: FeedTransferAnswer) -> FeedFetchError? {
        let host = (answer.finalURL ?? answer.originalURL).map(FeedHost.of) ?? FeedHost.serverName
        if let failure = FeedFetchError.from(status: answer.status, host: host, retryAfter: answer.retryAfter) {
            return failure
        }
        if let original = answer.originalURL, let final = answer.finalURL,
           !WebAddressKind.isLocal(original), WebAddressKind.isLocal(final) {
            return .connectionFailed(host: FeedHost.of(original), reason: FeedFetchError.redirectedToLocalNetworkReason)
        }
        return nil
    }

    /// Takes the file the system downloaded to `location` for the transfer
    /// named `name`, the task `taskIdentifier`'s, answered with `answer`:
    /// moves it into `folder` with its note, and returns it, or returns why
    /// it is no file of the item's (`refusal(of:)`), or why it could not be
    /// kept. It runs on the session's queue, and must finish before the
    /// delegate's method returns.
    static func receive(
        _ location: URL,
        name: FeedTransferName,
        taskIdentifier: Int,
        answer: FeedTransferAnswer,
        into folder: URL
    ) -> Result<FeedArrivedFile, FeedFetchError> {
        if let refusal = refusal(of: answer) {
            return .failure(refusal)
        }
        let stem = "\(name.key.fileStem)-\(taskIdentifier)"
        let file = folder.appendingPathComponent(stem + fileSuffix, isDirectory: false)
        let note = folder.appendingPathComponent(stem + noteSuffix, isDirectory: false)
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: file.path) {
                try fileManager.removeItem(at: file)
            }
            try fileManager.moveItem(at: location, to: file)
            // The note comes second: a file with no note is swept at the
            // next launch, while a note with no file would name nothing.
            let said = Note(name: name, mimeType: answer.mimeType, finalURL: answer.finalURL)
            try SavedFile.write(JSONEncoder().encode(said), to: note)
        } catch {
            try? fileManager.removeItem(at: file)
            let host = (answer.finalURL ?? answer.originalURL).map(FeedHost.of) ?? FeedHost.serverName
            return .failure(.connectionFailed(host: host, reason: error.localizedDescription))
        }
        return .success(FeedArrivedFile(name: name, file: file, mimeType: answer.mimeType, finalURL: answer.finalURL))
    }

    /// The files kept in `folder` from an earlier run of the app, each with
    /// what its note says. Whatever else is there, a file without a note or
    /// a note without a file, is removed: nothing would ever take it.
    static func parked(in folder: URL) -> [FeedArrivedFile] {
        let fileManager = FileManager.default
        let names = Set((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [])
        var kept: Set<String> = []
        var files: [FeedArrivedFile] = []
        for noteName in names.sorted() where noteName.hasSuffix(noteSuffix) {
            let fileName = String(noteName.dropLast(noteSuffix.count)) + fileSuffix
            let noteFile = folder.appendingPathComponent(noteName, isDirectory: false)
            guard names.contains(fileName), let data = try? Data(contentsOf: noteFile),
                  let note = try? JSONDecoder().decode(Note.self, from: data) else { continue }
            kept.formUnion([noteName, fileName])
            files.append(FeedArrivedFile(
                name: note.name,
                file: folder.appendingPathComponent(fileName, isDirectory: false),
                mimeType: note.mimeType,
                finalURL: note.finalURL
            ))
        }
        for stray in names.subtracting(kept) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(stray, isDirectory: false))
        }
        return files
    }

    /// Hands the arrived file `arrived` over: moves it to `destination`,
    /// where the download manager imports it from, and removes its note.
    /// - Throws: What the move failed with; the file and its note then go.
    static func hand(_ arrived: FeedArrivedFile, to destination: URL) throws {
        let fileManager = FileManager.default
        defer { discard(arrived) }
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: arrived.file, to: destination)
    }

    /// Removes the arrived file `arrived` and its note; one already gone, as
    /// after it was handed over, removes nothing.
    static func discard(_ arrived: FeedArrivedFile) {
        try? FileManager.default.removeItem(at: arrived.file)
        try? FileManager.default.removeItem(at: note(of: arrived.file))
    }

    /// The note beside the arrived file `file`.
    private static func note(of file: URL) -> URL {
        let stem = String(file.lastPathComponent.dropLast(fileSuffix.count))
        return file.deletingLastPathComponent().appendingPathComponent(stem + noteSuffix, isDirectory: false)
    }
}

// MARK: - The Session, as the Transfers Use It

/// One download task of the session, as the transfers use it: the system's,
/// or a test's stand-in.
protocol FeedTransferTask: AnyObject, Sendable {
    /// The task's identifier in its session.
    var transferIdentifier: Int { get }
    /// The name the task carries through the system.
    var transferDescription: String? { get set }
    /// Whether the request the task sends may go over cellular data, as the
    /// request itself says (`URLRequest.allowsCellularAccess`); nil for a
    /// task that holds no request. A task made from resume data holds the
    /// request the resume data was made with, so this says the cellular
    /// choice in force when its transfer first began.
    var requestAllowsCellular: Bool? { get }
    /// Starts the task.
    func resume()
    /// Stops the task; the system forgets what it downloaded, the partial
    /// file of resume data the task was made from included.
    func cancel()
}

extension URLSessionDownloadTask: FeedTransferTask {
    var transferIdentifier: Int { taskIdentifier }

    var transferDescription: String? {
        get { taskDescription }
        set { taskDescription = newValue }
    }

    /// The request the task sends now, after any redirect, or the one it was
    /// made with.
    var requestAllowsCellular: Bool? {
        (currentRequest ?? originalRequest)?.allowsCellularAccess
    }
}

/// The session the transfers run in, as they use it: the system's background
/// session (`FeedBackgroundSession`), or a test's stand-in.
protocol FeedTransferSession: Sendable {
    /// A task, not yet started, that downloads what `request` asks for.
    func makeTask(for request: URLRequest) -> any FeedTransferTask
    /// A task, not yet started, that goes on from `resumeData`.
    func makeTask(resumingFrom resumeData: Data) -> any FeedTransferTask
    /// The session's tasks that have not ended, those an earlier run of the
    /// app started among them.
    func tasks() async -> [any FeedTransferTask]
}

/// What the session's delegate tells the transfers, each on the main actor,
/// in the order the session told them.
struct FeedTransferEvents: Sendable {
    /// A task wrote more of its file: its identifier, the bytes written, and
    /// the bytes expected (or -1).
    var progressed: @MainActor (_ taskIdentifier: Int, _ written: Int64, _ expected: Int64) -> Void
    /// A task ended.
    var ended: @MainActor (FeedTransferEnd) -> Void
    /// Every event the system woke the app for has been delivered.
    var finishedEvents: @MainActor () -> Void
}

// MARK: - The System's Background Session

/// The one background `URLSession` the iPhone's episode downloads run in
/// (FR53, phase F3). The system carries its transfers in a process of its
/// own, so they go on while TextMouth is suspended or ended by the system,
/// and it wakes or launches TextMouth to deliver them
/// (`sessionSendsLaunchEvents`).
///
/// Like the feed network's own sessions it caches nothing and keeps and
/// sends no cookie. A transfer may wait a week for a network it is allowed,
/// as resume data is kept (`FeedDownloadManager.resumeDataLifetime`), since
/// a background session waits for connectivity rather than failing. Cellular
/// data is allowed or not request by request (`FeedBackgroundTransfers`).
final class FeedBackgroundSession: FeedTransferSession {
    /// The session's identifier, which the system hands back to the app
    /// delegate with the events of a session whose app it had to launch.
    static let identifier = "com.textmouth.TextMouth.iOS.feeds.downloads" // l10n: no (a URL session's identifier)

    /// The system's session.
    private let session: URLSession

    /// The session `identifier`, telling `events` what its tasks do, moving
    /// each finished file into `arrivedFolder`, and noting in `hostWaits` a
    /// server that asked to be left alone. Making it connects to the
    /// transfers an earlier run of the app left, whose ends then follow.
    init(identifier: String = FeedBackgroundSession.identifier, arrivedFolder: URL, hostWaits: FeedHostWaits, events: FeedTransferEvents) {
        session = URLSession(
            configuration: Self.configuration(identifier: identifier),
            delegate: FeedBackgroundSessionDelegate(arrivedFolder: arrivedFolder, hostWaits: hostWaits, events: events),
            delegateQueue: nil
        )
    }

    /// The configuration of the background session `identifier`.
    static func configuration(identifier: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        // The system wakes or launches the app to deliver what finished.
        configuration.sessionSendsLaunchEvents = true
        // A download the listener asked for starts now, not when the system
        // finds a good moment.
        configuration.isDiscretionary = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        // A week, as long as resume data is kept, which is also Apple's own
        // figure: "The default value is 7 days" (`timeoutIntervalForResource`).
        configuration.timeoutIntervalForResource = FeedDownloadManager.resumeDataLifetime
        return configuration
    }

    func makeTask(for request: URLRequest) -> any FeedTransferTask {
        session.downloadTask(with: request)
    }

    func makeTask(resumingFrom resumeData: Data) -> any FeedTransferTask {
        session.downloadTask(withResumeData: resumeData)
    }

    func tasks() async -> [any FeedTransferTask] {
        await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
    }
}

/// The background session's one delegate, for every task (a background
/// session takes no delegate of a task's own, and outlives the process that
/// made its tasks). On the session's queue it moves each finished file into
/// the folder of arrived downloads before its method returns, and works out
/// how each task ended; everything else it passes to the main actor, in the
/// session's order.
///
/// Every stored property is a constant: what a finished task's file came to
/// is kept behind an unfair lock between the two calls the session makes for
/// it, both on its own queue.
///
/// Each method the session calls hands what it reads of its task, plain
/// values, to a method of the delegate's own (`wrote`, `received`,
/// `completed`, `eventsDelivered`), which a test calls without a session or
/// a transfer.
final class FeedBackgroundSessionDelegate: NSObject, URLSessionDownloadDelegate {
    /// Where finished files are kept.
    private let arrivedFolder: URL
    /// Notes a 429's Retry-After for the requests that follow (FU19).
    private let hostWaits: FeedHostWaits
    /// Told what the tasks do.
    private let events: FeedTransferEvents
    /// What each finished task's file came to, by the task's identifier,
    /// until the task's end is told.
    private let outcomes = OSAllocatedUnfairLock<[Int: Result<FeedArrivedFile, FeedFetchError>]>(initialState: [:])

    /// A delegate keeping files in `arrivedFolder` and telling `events`.
    init(arrivedFolder: URL, hostWaits: FeedHostWaits, events: FeedTransferEvents) {
        self.arrivedFolder = arrivedFolder
        self.hostWaits = hostWaits
        self.events = events
    }

    // MARK: What the Session Calls

    /// Passes the bytes written so far on (`wrote`).
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        wrote(totalBytesWritten, of: totalBytesExpectedToWrite, taskIdentifier: downloadTask.taskIdentifier)
    }

    /// Keeps the finished file at `location` (`received`), before this
    /// returns, after which the system deletes it.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        received(
            location,
            taskIdentifier: downloadTask.taskIdentifier,
            taskDescription: downloadTask.taskDescription,
            response: downloadTask.response as? HTTPURLResponse,
            originalURL: downloadTask.originalRequest?.url
        )
    }

    /// Tells how the task ended (`completed`).
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        completed(
            taskIdentifier: task.taskIdentifier,
            taskDescription: task.taskDescription,
            originalURL: task.originalRequest?.url,
            error: error
        )
    }

    /// Passes on that every event the system woke the app for was delivered
    /// (`eventsDelivered`).
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        eventsDelivered()
    }

    // MARK: What the Delegate Does

    /// Passes on that the task `taskIdentifier` has written `written` bytes
    /// of the `expected` (-1 when unknown).
    func wrote(_ written: Int64, of expected: Int64, taskIdentifier: Int) {
        onMain { $0.progressed(taskIdentifier, written, expected) }
    }

    /// Moves the finished file at `location` into the folder of arrived
    /// downloads, which must happen before the session's call returns,
    /// unless it is no file of its item's (`FeedTransferArrivals.refusal(of:)`),
    /// and keeps what it came to for the task's end. The file of a task that
    /// carries no name of this app's (`taskDescription`) is left for the
    /// system to delete.
    func received(
        _ location: URL,
        taskIdentifier: Int,
        taskDescription: String?,
        response: HTTPURLResponse?,
        originalURL: URL?
    ) {
        guard let name = FeedTransferName(taskDescription: taskDescription) else { return }
        let answer = FeedTransferAnswer(
            status: response?.statusCode ?? 0,
            mimeType: response?.mimeType,
            originalURL: originalURL,
            finalURL: response?.url,
            retryAfter: response.flatMap { hostWaits.note($0) }
        )
        let outcome = FeedTransferArrivals.receive(
            location,
            name: name,
            taskIdentifier: taskIdentifier,
            answer: answer,
            into: arrivedFolder
        )
        outcomes.withLock { $0[taskIdentifier] = outcome }
    }

    /// Tells how the task `taskIdentifier` ended: with its file, or why it
    /// failed and what a later transfer can go on from.
    func completed(taskIdentifier: Int, taskDescription: String?, originalURL: URL?, error: Error?) {
        let outcome = outcomes.withLock { $0.removeValue(forKey: taskIdentifier) }
        let host = originalURL.map(FeedHost.of) ?? FeedHost.serverName
        let result: FeedTransferResult
        if let error {
            let details = (error as NSError).userInfo
            result = .failed(
                .from(error, host: host),
                resumeData: details[NSURLSessionDownloadTaskResumeData] as? Data,
                // The system says why it ended a transfer itself, as when the
                // person closes the app from the app switcher; a transfer the
                // app cancelled has no such reason.
                endedBySystem: details[NSURLErrorBackgroundTaskCancelledReasonKey] != nil
            )
        } else {
            switch outcome {
            case .success(let arrived)?:
                result = .arrived(arrived)
            case .failure(let failure)?:
                result = .failed(failure, resumeData: nil, endedBySystem: false)
            case nil:
                result = .failed(
                    .connectionFailed(host: host, reason: FeedFetchError.endedWithoutAFileReason),
                    resumeData: nil,
                    endedBySystem: false
                )
            }
        }
        // A file that arrived for a task that then failed is no download.
        if error != nil, case .success(let arrived)? = outcome {
            FeedTransferArrivals.discard(arrived)
        }
        let end = FeedTransferEnd(
            taskIdentifier: taskIdentifier,
            name: FeedTransferName(taskDescription: taskDescription),
            result: result
        )
        onMain { $0.ended(end) }
    }

    /// Passes on that every event the system woke the app for was delivered.
    func eventsDelivered() {
        onMain { $0.finishedEvents() }
    }

    /// Runs `tell` with the events on the main actor, after everything
    /// passed on before it: the main queue keeps the session's order.
    private func onMain(_ tell: @escaping @MainActor @Sendable (FeedTransferEvents) -> Void) {
        let events = events
        DispatchQueue.main.async {
            MainActor.assumeIsolated { tell(events) }
        }
    }
}
