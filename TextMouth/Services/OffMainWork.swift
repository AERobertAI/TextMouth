import Foundation

/// Runs blocking work on a dispatch queue so that waiting on a drive or
/// network holds neither the main actor nor a Swift cooperative thread.
enum OffMainWork {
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
