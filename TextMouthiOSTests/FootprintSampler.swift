import Darwin
import Foundation
import os

/// Samples the process's physical memory footprint as fast as a thread can,
/// from `start()` to `stop()`, and keeps the highest, above the first.
///
/// The footprint is the number iOS judges an app's memory by (`phys_footprint`
/// of `task_vm_info`). The thread never sleeps: it yields between samples, so
/// no guessed wait stands between a peak and its sample.
///
/// Shared by the tests that measure a peak on GitHub's simulator: the exports'
/// (`PhoneExportPeakMemoryTests`) and Search Library's (`PhoneLibrarySearchMemoryTests`).
final class FootprintSampler: Sendable {
    /// What the thread keeps: whether to go on, the first reading, and the highest.
    private struct State {
        var running = true
        var first: UInt64?
        var highest: UInt64 = 0
        var stepHigh: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Starts sampling on a thread of its own, after a first reading taken here.
    func start() {
        record(Self.footprint())
        Thread.detachNewThread { [self] in
            while state.withLock({ $0.running }) {
                record(Self.footprint())
                sched_yield()
            }
        }
    }

    /// Stops sampling and returns the most the footprint rose above its first
    /// reading, in bytes.
    func stop() -> UInt64 {
        record(Self.footprint())
        return state.withLock { state in
            state.running = false
            return state.highest &- (state.first ?? state.highest)
        }
    }

    /// A boundary between steps of one measurement (FU131). Report the
    /// footprint now, this step's high and the run's high, all above the
    /// same starting point. Keep sampling through the boundary.
    func checkpoint() -> (now: UInt64, step: UInt64, peak: UInt64) {
        let now = Self.footprint()
        return state.withLock { state in
            let first = state.first ?? now
            let step = max(state.stepHigh, now)
            state.stepHigh = now
            state.highest = max(state.highest, step)
            return (max(first, now) - first, max(first, step) - first, state.highest - first)
        }
    }

    /// Notes one reading.
    private func record(_ reading: UInt64) {
        state.withLock { state in
            if state.first == nil { state.first = reading }
            state.highest = max(state.highest, reading)
            state.stepHigh = max(state.stepHigh, reading)
        }
    }

    /// The process's physical footprint now, in bytes; 0 if the system won't say.
    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), reboundPointer, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}
