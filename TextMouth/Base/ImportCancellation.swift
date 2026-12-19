import Foundation

/// Asked between the steps of a long import whether the reader cancelled
/// it; the import stops at its next step once it returns true.
package typealias ImportCancellationCheck = @Sendable () -> Bool

/// Thrown inside an import when its cancellation check says to stop. A ZIP
/// batch catches it and reports where it stopped, so it never reaches the
/// reader as a failure; any other import's end is told in its own words (B85).
package struct ImportCancelled: LocalizedError, Equatable {
    /// Makes one, as the initializer Swift writes does; written out so that code outside
    /// this module can call it (FR76).
    package init() {}

    /// What the listener hears of an import that Cancel stopped.
    package var errorDescription: String? {
        // Translators: What VoiceOver says once an import the user cancelled has stopped. It also follows, as a sentence of its own, the sentence that a book stays as it was, when its reload from the web was cancelled.
        InterfaceText.line("importCancelled.sentence", "Import cancelled.")
    }
}

/// The cancellation the library's queued imports share (TODO I05):
/// cancelling it stops each of them at its next check. The library cancels
/// on the main thread while imports check on the import queue, so the flag
/// is locked.
package final class ImportCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    /// What running work asked to be told when this is cancelled, so that
    /// work stuck in a wait (a child process) is stopped at once rather
    /// than at the next check. Removed as the work ends.
    private var handlers: [UUID: @Sendable () -> Void] = [:]

    /// Makes one, as the initializer Swift writes does; written out so that code outside
    /// this module can call it (FR76).
    package init() {}

    /// The cancellation of the import queue's import running on this thread,
    /// or nil outside one. The queue binds it around each import it runs
    /// (`SerialImportQueue.enqueue`), and work an import does on its own
    /// thread, such as a conversion by textutil, reads it before it hands
    /// work to another thread, as `DocumentByteLimit.current` is read. A
    /// conversion outside an import (the reader, startup maintenance) finds
    /// nil and is never stopped by an import's Cancel.
    @TaskLocal package static var current: ImportCancellation? = nil

    /// Whether the imports sharing this cancellation are to stop.
    package var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// Stops the imports sharing this cancellation at their next check, and
    /// tells the work running under `whileRunning(_:then:)` to stop now.
    package func cancel() {
        lock.lock()
        cancelled = true
        let running = Array(handlers.values)
        handlers.removeAll()
        lock.unlock()
        // Outside the lock: a handler may take locks of its own.
        for stop in running { stop() }
    }

    /// Runs `body` with `stop` registered to run, once, if this is
    /// cancelled before `body` ends: at once when it already is. `stop` is
    /// called on the cancelling thread and must not block; it is withdrawn
    /// when `body` ends, however it ends.
    package func whileRunning<Value>(_ stop: @escaping @Sendable () -> Void, then body: () throws -> Value) rethrows -> Value {
        let key = UUID()
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled { handlers[key] = stop }
        lock.unlock()
        if alreadyCancelled { stop() }
        defer {
            lock.lock()
            handlers[key] = nil
            lock.unlock()
        }
        return try body()
    }

    /// This cancellation as the check an import asks.
    package var check: ImportCancellationCheck {
        { [self] in isCancelled }
    }

    /// The one check for work that runs on the import's own thread with no
    /// child process to kill, such as one of TextMouth's own readers parsing
    /// a very large file: stops it at once when the import running on this
    /// thread has been cancelled, as a conversion by textutil ends
    /// (`TextutilConverter`), and does nothing outside an import, where
    /// there is no `current`. Cheap enough to call every few thousand steps
    /// of a loop: it reads a task-local and takes one short lock.
    /// - Throws: `ImportCancelled`.
    package static func throwIfCancelled() throws {
        if current?.isCancelled == true { throw ImportCancelled() }
    }

    /// What `body` reads of a file that an import can do without, such as
    /// the title and author the file names, or nil when it cannot be read.
    /// It is a `try?` that hears Cancel: a plain one takes a Cancel for a
    /// file that names nothing, and the import goes on (B78).
    /// - Throws: `ImportCancelled`, and no other error.
    @discardableResult
    package static func attempt<Value>(_ body: () throws -> Value?) throws -> Value? {
        do {
            return try body()
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            return nil
        }
    }

    /// Records in the console and the debug log that the import of
    /// `fileName` was cancelled, and where it stopped:
    /// `IMPORT_CANCELLED: <file>: <where>`, an event on one line
    /// (`DiagnosticLog`).
    package static func log(_ fileName: String, stopped place: String) {
        DiagnosticLog.event(.import, "IMPORT_CANCELLED: \(fileName): \(place)")
    }
}
