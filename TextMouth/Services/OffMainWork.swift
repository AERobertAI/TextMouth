import Foundation
import TextMouthBase
import os

/// Runs blocking work on a dispatch queue so that waiting on a drive or
/// network holds neither the main actor nor a Swift cooperative thread.
/// As in StableSort, keep one implementation of each bridge. Otherwise
/// each result type gets its own continuations and dispatch closures.
enum OffMainWork {
    /// The calling thread's priority for work it waits for. A thread
    /// without a priority of its own gets the default.
    static func callerQoS() -> DispatchQoS {
        let qos = DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default
        return DispatchQoS(qosClass: qos == .unspecified ? .default : qos, relativePriority: 0)
    }

    /// A fresh serial queue at the waiting thread's priority. A semaphore
    /// cannot lend the work that priority (B39). On the shared utility
    /// queue, a sync write once started after 53 seconds, past its 30-second
    /// limit, while all the pool's threads were busy (B54).
    static func detachedQueue() -> DispatchQueue {
        DispatchQueue(label: "com.textmouth.sync-coordination", qos: callerQoS())
    }

    /// What `work` returns, once it has run on `queue`: a global queue,
    /// unless the caller passes a queue of its own, such as a serial queue
    /// that keeps its work in order. What it logs names no more of a private
    /// book than the caller's own lines do, as with `AsyncBridge`.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func run<Value: Sendable>(
        on queue: DispatchQueue = .global(qos: .userInitiated),
        _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        let privateBook = DiagnosticLog.protectedBookID
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: DiagnosticLog.$protectedBookID.withValue(privateBook, operation: work))
            }
        }
    }

    /// Like `run(on:_:)`, passing a thrown error back to the caller.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func runThrowing<Value: Sendable>(
        on queue: DispatchQueue = .global(qos: .userInitiated),
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await run(on: queue) { Result { try work() } }.get()
    }
}
