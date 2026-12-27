import Foundation
import os

/// Runs blocking work on a dispatch queue so that waiting on a drive or
/// network holds neither the main actor nor a Swift cooperative thread.
enum OffMainWork {
    /// The calling thread's priority for work it waits for. A thread
    /// without a priority of its own gets the default.
    static func callerQoS() -> DispatchQoS {
        let qos = DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .default
        return DispatchQoS(qosClass: qos == .unspecified ? .default : qos, relativePriority: 0)
    }

    /// Give each call a serial queue at its waiter's priority. A semaphore
    /// cannot lend the work that priority (B39). On the shared utility
    /// queue, a sync write once started after 53 seconds, past its 30-second
    /// limit, while all the pool's threads were busy (B54).
    static func runDetached(at qos: DispatchQoS = callerQoS(), _ work: @escaping @Sendable () -> Void) {
        DispatchQueue(label: "com.textmouth.sync-coordination", qos: qos).async(execute: work)
    }

    /// What `work` returns, once it has run on `queue`: a global queue,
    /// unless the caller passes a queue of its own, such as a serial queue
    /// that keeps its work in order.
    static func run<Value: Sendable>(
        on queue: DispatchQueue = .global(qos: .userInitiated),
        _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }

    /// Like `run(on:_:)`, passing a thrown error back to the caller.
    static func runThrowing<Value: Sendable>(
        on queue: DispatchQueue = .global(qos: .userInitiated),
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await run(on: queue) { Result { try work() } }.get()
    }
}
