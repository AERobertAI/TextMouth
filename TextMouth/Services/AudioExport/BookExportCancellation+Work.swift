import TextMouthBase
import TextMouthExport

extension BookExportCancellation {
    /// Runs `work` on the bridge's task and waits for it to finish cleaning
    /// up. Stop cancels that task through the same token used for child
    /// processes. A decoder can return its own error on cancellation, or
    /// finish one buffer later. In either case report Stop to the listener.
    func waitForAudio<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) throws -> Value {
        try checkCancelled()
        let result = Result { try AsyncBridge.waitForResult(cancelledBy: childProcesses, of: work) }
        try checkCancelled()
        return try result.get()
    }
}
