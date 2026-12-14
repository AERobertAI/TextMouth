import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - Downloading a File (FR03)

/// A file a download finished, moved where it waits for its import.
package struct FeedDownloadedFile: Sendable {
    /// Where the file is now.
    package var file: URL
    /// The MIME type the server gave it.
    package var mimeType: String?
    /// The address it came from, after any redirects.
    package var finalURL: URL

    /// A finished file at `file`, of `mimeType`, from `finalURL`: also made
    /// by the app's own transport of episodes (FR53, phase F3), which is why
    /// it is spelled out.
    package init(file: URL, mimeType: String?, finalURL: URL) {
        self.file = file
        self.mimeType = mimeType
        self.finalURL = finalURL
    }
}

/// Why a download did not finish, with the resume data a later download can
/// go on from, when the server allows that: the request was a GET of a file
/// that has not changed, whose server sends an ETag or Last-Modified date
/// and serves byte ranges, and the system still keeps the part downloaded.
package struct FeedTransferFailure: Error, Sendable {
    /// Why the download stopped.
    package var error: FeedFetchError
    /// Where a later download can go on from, if anywhere.
    package var resumeData: Data?

    /// A failure for `error`, with the resume data to go on from: also made
    /// by the app's own transport of episodes (FR53, phase F3).
    package init(error: FeedFetchError, resumeData: Data?) {
        self.error = error
        self.resumeData = resumeData
    }
}

/// One download's transfer, which quitting can stop while keeping what it
/// downloaded (FR03). Cancelling the task that awaits the download forgets
/// that part, as the listener's Cancel means to; `stopKeepingResumeData()`
/// keeps it as resume data instead, which a later download goes on from.
///
/// Every stored property is a constant: the download task, once the
/// transfer has started, is kept behind an unfair lock, since the transfer
/// starts in the download's own task.
package final class FeedTransferHandle: Sendable {
    /// The transfer's download task, once it has started.
    private let task = OSAllocatedUnfairLock<URLSessionDownloadTask?>(initialState: nil)

    /// A handle on a transfer that has not started.
    package init() {}

    /// Names `downloadTask` as the transfer's task.
    package func attach(_ downloadTask: URLSessionDownloadTask) {
        task.withLock { $0 = downloadTask }
    }

    /// Forgets the transfer's task once the transfer has ended, so stopping
    /// finds nothing left to stop.
    package func detach() {
        task.withLock { $0 = nil }
    }

    /// Stops the transfer, keeping what it downloaded: the resume data the
    /// server allows, or nil when it allows none, or the transfer never
    /// started or has ended. The download awaiting the transfer then fails
    /// as cancelled.
    package func stopKeepingResumeData() async -> Data? {
        guard let running = task.withLock({ $0 }) else { return nil }
        return await running.cancelByProducingResumeData()
    }
}

extension FeedNetwork {
    /// Downloads the file at `url` into `destination` with
    /// `downloadSession`, or goes on from `resumeData` where a download
    /// stopped. `progress` hears the bytes written and the bytes expected (or
    /// -1), on the session's queue, as they arrive. Redirects are followed
    /// to http and https addresses only, never from beyond the listener's
    /// own network into it, and an answer other than a success fails. Cancelling the task that awaits this stops the download, even
    /// before it begins; `handle`, when given, can stop it keeping its
    /// resume data instead.
    /// - Throws: `FeedTransferFailure`.
    package func download(
        _ url: URL,
        resumingFrom resumeData: Data?,
        to destination: URL,
        discretionary: Bool,
        handle: FeedTransferHandle? = nil,
        progress: @escaping @Sendable (_ written: Int64, _ expected: Int64) -> Void
    ) async throws -> FeedDownloadedFile {
        // A download whose task is cancelled already, as Cancel Download can
        // cancel one before its task first runs, ends here as cancelled,
        // whatever else would stop it, before any URLSession task exists.
        // Below, `onCancel` would run at once for such a task, cancelling
        // the URLSession task before the operation gives it its delegate,
        // and URLSession can then report the task's end to no one: the
        // download would wait for good, and no download after it would
        // start (board #4438). The resume data goes back with the failure,
        // so the partial file it names goes, as with any download cancelled.
        if Task.isCancelled {
            throw FeedTransferFailure(error: .cancelled, resumeData: resumeData)
        }
        let host = FeedHost.of(url)
        guard FeedTransport.isWebAddress(url) else {
            throw FeedTransferFailure(error: .notAWebAddress, resumeData: nil)
        }
        guard reachability.isOnline() else {
            throw FeedTransferFailure(error: .offline, resumeData: resumeData)
        }
        // A server that said 429 with a Retry-After is left alone until
        // then (FU19), as a fetch leaves it; the part downloaded is kept.
        if let until = hostWaits.wait(for: url) {
            throw FeedTransferFailure(error: .tooManyRequests(host: host, retryAfter: until), resumeData: resumeData)
        }
        let task = resumeData.map { downloadSession.downloadTask(withResumeData: $0) }
            ?? downloadSession.downloadTask(with: request(for: url, discretionary: discretionary))
        handle?.attach(task)
        defer { handle?.detach() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FeedDownloadedFile, Error>) in
                let delegate = FeedDownloadTaskDelegate(
                    destination: destination,
                    host: host,
                    hostWaits: hostWaits,
                    progress: progress,
                    continuation: continuation
                )
                task.delegate = delegate
                // Cancelled since the check above, the download ends here as
                // cancelled, its URLSession task never resumed.
                task.resumeUnlessCancelled { delegate.finishCancelled(resumeData: resumeData) }
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// One download task's delegate: it passes progress on, moves the finished
/// file to its destination before the session deletes it, follows
/// redirects only to http and https addresses, and resumes the download
/// that waits for it once, when the task completes, with the file or why it
/// failed and the resume data to go on from, or as cancelled when the
/// download was cancelled before the task could report to it
/// (`finishCancelled(resumeData:)`), whichever comes first.
///
/// Every stored property is a constant: what the task reports is kept in
/// `state`, behind an unfair lock, since URLSession calls the delegate on a
/// queue of its own.
private final class FeedDownloadTaskDelegate: NSObject, URLSessionDownloadDelegate {
    /// What the task has reported so far.
    private struct State {
        var moved = false
        var failure: FeedFetchError?
        var mimeType: String?
        var finalURL: URL?
        /// Why a redirect was not followed, after which the download was
        /// stopped (`FeedFetchError.refusingRedirect`).
        var refusedRedirect: FeedFetchError?
    }

    /// Where the finished file goes.
    private let destination: URL
    /// The host a failure names.
    private let host: String
    /// Notes a 429's Retry-After for the requests that follow (FU19).
    private let hostWaits: FeedHostWaits
    /// Hears the bytes written and expected.
    private let progress: @Sendable (Int64, Int64) -> Void
    /// The download waiting for the task, resumed once at most.
    private let continuation: FeedOnceContinuation<FeedDownloadedFile>
    /// What the task has reported, guarded by its lock.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// A delegate moving the finished file to `destination`.
    init(
        destination: URL,
        host: String,
        hostWaits: FeedHostWaits,
        progress: @escaping @Sendable (Int64, Int64) -> Void,
        continuation: CheckedContinuation<FeedDownloadedFile, Error>
    ) {
        self.destination = destination
        self.host = host
        self.hostWaits = hostWaits
        self.progress = progress
        self.continuation = FeedOnceContinuation(continuation)
    }

    /// Passes the bytes written so far on.
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    /// Moves the finished file to its destination, which must happen before
    /// this returns, unless the server answered with an error, whose body is
    /// no file of the item's.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let response = downloadTask.response as? HTTPURLResponse
        let finalHost = response?.url.map(FeedHost.of) ?? host
        let retryAfter = response.flatMap { hostWaits.note($0) }
        if let failure = FeedFetchError.from(status: response?.statusCode ?? 0, host: finalHost, retryAfter: retryAfter) {
            state.withLock { $0.failure = failure }
            return
        }
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: location, to: destination)
            state.withLock {
                $0.moved = true
                $0.mimeType = response?.mimeType
                $0.finalURL = response?.url
            }
        } catch {
            state.withLock { $0.failure = .connectionFailed(host: finalHost, reason: error.localizedDescription) }
        }
    }

    /// Follows a redirect only to an http or https address, and never from
    /// an address beyond the listener's own network to one on it
    /// (`FeedFetchError.refusingRedirect`): the download then stops, saying why.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, FeedTransport.isWebAddress(url) else {
            completionHandler(nil)
            return
        }
        if let refusal = FeedFetchError.refusingRedirect(from: task.originalRequest?.url, by: response, to: url) {
            state.withLock { $0.refusedRedirect = refusal }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    /// Resumes the download with the file, or why it failed and where to go
    /// on from.
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished = state.withLock { $0 }
        if let refusal = finished.refusedRedirect {
            // Stopped on purpose at a redirect: why, not the cancellation it caused.
            continuation.resume(throwing: FeedTransferFailure(error: refusal, resumeData: nil))
        } else if let error {
            let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            continuation.resume(throwing: FeedTransferFailure(error: .from(error, host: host), resumeData: resumeData))
        } else if let failure = finished.failure {
            continuation.resume(throwing: FeedTransferFailure(error: failure, resumeData: nil))
        } else if finished.moved {
            continuation.resume(returning: FeedDownloadedFile(
                file: destination,
                mimeType: finished.mimeType,
                finalURL: finished.finalURL ?? task.originalRequest?.url ?? destination
            ))
        } else {
            continuation.resume(throwing: FeedTransferFailure(
                error: .connectionFailed(host: host, reason: FeedFetchError.endedWithoutAFileReason),
                resumeData: nil
            ))
        }
    }

    /// Ends the download as cancelled, unless the task's end has already
    /// ended it: for a download cancelled before its URLSession task had
    /// this delegate, whose end may then reach no one
    /// (`URLSessionTask.resumeUnlessCancelled(otherwise:)`). `resumeData` is
    /// what the download went on from, which goes back with the failure.
    func finishCancelled(resumeData: Data?) {
        continuation.resume(throwing: FeedTransferFailure(error: .cancelled, resumeData: resumeData))
    }
}
