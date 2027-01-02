import Foundation
import TextMouthBase

/// What a command in Terminal and the TextMouth that runs say to each other
/// (FR132). Only the app changes its library, so a command asks it to,
/// through a Unix socket in a folder that only this user can open.
///
/// A connection carries one request and its answer. After the answer to an
/// import, both sides go on talking on it until the import is over
/// (`ImportNews`, `ImportReply`). Each message is a frame: four bytes of
/// length, the highest first, and as many bytes of JSON,
/// `{"version": 2, "body": …}`. Every version of TextMouth keeps the frame
/// and `version` as they are, so that a command always finds out that the
/// app which runs is another version than its own.
enum AppChannel {
    /// Goes up with every change to a message. The two sides come from one
    /// app, and differ only while an app that has since been updated still
    /// runs.
    static let version = 2
    /// The most bytes of JSON in one frame. A longer one isn't read.
    static let largestFrame = 1 << 20

    /// Why no answer came through.
    enum Problem: Error {
        /// The other side ended, was too slow, or said something else.
        case lost
        /// The other side speaks another version.
        case otherVersion
    }

    /// The outside of every message.
    private struct Envelope<Body: Codable>: Codable {
        let version: Int
        let body: Body
    }

    /// All that is read of a message before its version is known.
    private struct Version: Decodable {
        let version: Int
    }

    /// `body` as the JSON of a frame.
    static func encode(_ body: some Codable) throws -> Data {
        try JSONEncoder().encode(Envelope(version: version, body: body))
    }

    /// The body of a frame's JSON, once its version is this one's. A
    /// request, a way of removing or an answer that this version doesn't
    /// know is an error, and never taken for one it does.
    static func decode<Body: Codable>(_ type: Body.Type, from data: Data) throws -> Body {
        guard try JSONDecoder().decode(Version.self, from: data).version == version else { throw Problem.otherVersion }
        return try JSONDecoder().decode(Envelope<Body>.self, from: data).body
    }

    // MARK: - The Socket

    /// Where the app listens in `folder`.
    static func socketFile(in folder: URL) -> URL {
        folder.appendingPathComponent("app", isDirectory: false)
    }

    /// Calls `use`, which is `bind` or `connect`, with a new socket and the
    /// address of `file`. The system takes a path of up to 252 bytes, more
    /// than `sockaddr_un` has room for, so the address is put together here.
    /// - Returns: The socket, or nil when `use` failed.
    static func socket(at file: URL, _ use: (Int32, UnsafePointer<sockaddr>?, socklen_t) -> Int32) -> Int32? {
        let path = Array(file.path.utf8)
        guard path.count <= 252 else { return nil }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        // Its own length, the kind of address, the path and a zero.
        let address = [UInt8(path.count + 3), UInt8(AF_UNIX)] + path + [0]
        let result = address.withUnsafeBytes { bytes in
            use(descriptor, bytes.baseAddress?.assumingMemoryBound(to: sockaddr.self), socklen_t(bytes.count))
        }
        guard result == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
}

/// One end of a connection, with the same user at the other end.
final class AppConnection: Sendable {
    /// How long either side waits for a frame that the other has begun, or
    /// for the other to take one.
    static let patience: TimeInterval = 5

    private let socket: Int32

    /// Takes over `socket`, a connected one, and closes it when it is done
    /// with, or at once when another user is at the other end.
    init(_ socket: Int32) throws {
        var user = uid_t(), group = gid_t()
        guard getpeereid(socket, &user, &group) == 0, user == geteuid() else {
            close(socket)
            throw AppChannel.Problem.lost
        }
        self.socket = socket
        // Neither a program started meanwhile nor one that has gone may
        // hold this up: no inheriting, no signal, no call that waits.
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
    }

    /// The command's end, connected to the app that listens in `folder`;
    /// nil when none does.
    convenience init?(toAppIn folder: URL) {
        guard let socket = AppChannel.socket(at: AppChannel.socketFile(in: folder), connect) else { return nil }
        do { try self.init(socket) } catch { return nil }
    }

    deinit { close(socket) }

    /// Whether the other side is still there: a command that was stopped,
    /// or gave up, is not.
    var isOpen: Bool {
        var byte: UInt8 = 0
        let count = recv(socket, &byte, 1, MSG_PEEK)
        return count > 0 || (count < 0 && errno == EAGAIN)
    }

    /// Waits until bytes can be received (`POLLIN`) or sent (`POLLOUT`), or
    /// the other side has ended; false once `seconds` have passed.
    func isReady(for events: Int32 = POLLIN, within seconds: TimeInterval) -> Bool {
        var entry = pollfd(fd: socket, events: Int16(events), revents: 0)
        return poll(&entry, 1, Int32((seconds * 1000).rounded(.up))) > 0
    }

    /// Sends `data` as one frame.
    /// - Parameter patience: How long the other side may take to have room
    ///   for it. However long, one that has gone ends the wait at once.
    func send(_ data: Data, patience: TimeInterval = AppConnection.patience) throws {
        guard data.count <= AppChannel.largestFrame else { throw AppChannel.Problem.lost }
        let frame = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
        try frame.withUnsafeBytes { bytes in
            try move(bytes.count, for: POLLOUT, within: patience) { done in
                Darwin.send(socket, bytes.baseAddress?.advanced(by: done), bytes.count - done, 0)
            }
        }
    }

    /// The frame that the other side sends.
    func receive() throws -> Data {
        let length = try receive(4).reduce(0) { $0 << 8 | Int($1) }
        guard length <= AppChannel.largestFrame else { throw AppChannel.Problem.lost }
        return try receive(length)
    }

    /// The next `count` bytes.
    private func receive(_ count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            try move(count, for: POLLIN, within: Self.patience) { done in
                recv(socket, bytes.baseAddress?.advanced(by: done), count - done, 0)
            }
        }
        return data
    }

    /// Calls `hear` on a background thread with each frame that comes from
    /// now on, and last with nil, once the other side has gone or what it
    /// says can't be read. The connection stays open until then.
    func listen(_ hear: @escaping @Sendable (Data?) -> Void) {
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .global(qos: .userInitiated))
        // It holds itself and the connection, until the cancel lets go of both.
        source.setEventHandler {
            let frame = try? self.receive()
            if frame == nil { source.cancel() }
            hear(frame)
        }
        source.activate()
    }

    /// Ends the talk for both sides, as if this one had gone.
    func end() {
        shutdown(socket, SHUT_RDWR)
    }

    /// Repeats `step`, which moves some bytes from where it is told on,
    /// until `count` have gone through. A side that sends a byte now and
    /// then has no more time than one that sends nothing.
    private func move(_ count: Int, for events: Int32, within patience: TimeInterval, _ step: (Int) -> Int) throws {
        let end = ProcessInfo.processInfo.systemUptime + patience
        var done = 0
        while done < count {
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { throw AppChannel.Problem.lost }
            // A signal can end the wait early, and then there is nothing
            // yet. One wait is no longer than the system can count.
            guard isReady(for: events, within: min(left, 60)) else { continue }
            let moved = step(done)
            guard moved > 0 || (moved < 0 && errno == EAGAIN) else { throw AppChannel.Problem.lost }
            done += max(moved, 0)
        }
    }
}

// MARK: - The App's Side

/// Takes what commands ask of the app, each on a connection of its own, and
/// answers on the main actor, where the library is.
@MainActor
final class AppChannelListener {
    /// Answers a request of the command at the other end of the connection,
    /// which `isOpen` while that command still waits. Nil: whoever got the
    /// request answers it there, and goes on talking.
    typealias Answer = @MainActor (AppRequest, AppConnection) -> AppAnswer?

    /// How many commands are served at once. Another is told to ask again.
    nonisolated static let mostAtOnce = 16

    /// The app's own, from its first Library window until it quits.
    private static var shared: AppChannelListener?

    private let listening: Int32
    private let source: any DispatchSourceRead
    private let answer: Answer
    private var served = 0

    /// Lets commands reach `library`. If that fails, it is logged, and the
    /// next Library window tries again. A process hosting tests never
    /// listens where the app does.
    static func attach(to library: LibraryViewModel) {
        guard shared == nil, !TextMouthRuntime.current.isHostedTest else { return }
        shared = AppChannelListener(in: MachineLocalPaths.terminalChannel) { [weak library] request, command in
            guard let library else { return .notYet }
            return library.answer(request) { command.isOpen }
        }
        if shared == nil {
            DiagnosticLog.event(.app, "TERMINAL_CHANNEL: commands can't reach TextMouth: \(String(cString: strerror(errno)))")
        }
    }

    /// Listens in `folder`, which becomes this user's alone. The latest
    /// TextMouth takes over from one that is just quitting, as when it opens
    /// again on another library, and from the file that one left behind. So
    /// no TextMouth removes the file as it quits: it may be the next one's.
    init?(in folder: URL, answer: @escaping Answer) {
        let file = AppChannel.socketFile(in: folder)
        var info = stat()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Neither a link to another place nor a folder of somebody else's.
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
              chmod(folder.path, 0o700) == 0, unlink(file.path) == 0 || errno == ENOENT,
              let socket = AppChannel.socket(at: file, bind) else { return nil }
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        guard listen(socket, SOMAXCONN) == 0 else {
            close(socket)
            return nil
        }
        listening = socket
        source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .main)
        self.answer = answer
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.accept() }
        }
        source.setCancelHandler { close(socket) }
        source.activate()
    }

    /// Ends it, for a test.
    func stop() {
        source.cancel()
    }

    /// Takes every connection that waits.
    private func accept() {
        while true {
            let socket = Darwin.accept(listening, nil, nil)
            guard socket >= 0 else { break }
            guard let caller = try? AppConnection(socket) else { continue }
            guard served < Self.mostAtOnce else {
                // A new connection has room for this, so nobody is waited for.
                try? caller.send(AppChannel.encode(AppAnswer.notYet))
                continue
            }
            served += 1
            Task {
                await serve(caller)
                served -= 1
            }
        }
        // With no file left to open, the caller stays in line, and this
        // would be called again at once, without end.
        guard errno == EMFILE || errno == ENFILE else { return }
        source.suspend()
        Task {
            try? await Task.sleep(for: .seconds(1))
            source.resume()
        }
    }

    /// Reads the request of `caller` and sends the answer, both off the main
    /// thread. One that hangs, sends too much or makes no sense gets none.
    private func serve(_ caller: AppConnection) async {
        let reply: AppAnswer
        do {
            let request = try await OffMainWork.runThrowing { try AppChannel.decode(AppRequest.self, from: caller.receive()) }
            guard let answer = answer(request, caller) else { return }
            reply = answer
        } catch AppChannel.Problem.otherVersion {
            // The version this is sent with tells the command what is wrong.
            reply = .notYet
        } catch {
            return
        }
        _ = await OffMainWork.run { try? caller.send(AppChannel.encode(reply)) }
    }
}
