import TextMouthExport

extension BookExportCancellation {
    /// How often work under way looks at the export's Stop: every tenth of a
    /// second, so Stop ends it within a fraction of a second.
    private static let checkInterval: Duration = .milliseconds(100)

    /// Runs `work` until it ends or the export is stopped, whichever comes
    /// first: beside it, a watch looks at this token every `checkInterval` and
    /// throws `CancellationError` once it is set. The first of the two to end
    /// decides, with the work's own end or error, or the watch's
    /// `CancellationError`; the other is then cancelled. Both have ended when
    /// this returns or throws, so work that follows its task's cancellation,
    /// as the audio renderer does, has cleaned up by then.
    func stopping<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: work)
            group.addTask {
                while !self.isCancelled {
                    try await Task.sleep(for: Self.checkInterval)
                }
                throw CancellationError()
            }
            // The first task to end: an error, the work's or the watch's, is
            // thrown here, and throwing out of the group cancels the other
            // task and waits for it. The watch never returns a value.
            guard let value = try await group.next() else { throw CancellationError() }
            // The work ended first: the watch is stopped, and the group waits
            // for it as it leaves.
            group.cancelAll()
            return value
        }
    }
}
