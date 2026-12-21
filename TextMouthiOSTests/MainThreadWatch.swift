import Darwin
import Foundation
import os

/// Notices that the main thread has stopped for good, prints where the threads
/// of a freeze stand, and ends the process, so that xcodebuild starts the test
/// host again for the next test.
///
/// A test cannot do this itself: it runs on the main thread. Used by the probe
/// of the keyboard freeze (B145), on GitHub's runner only.
final class MainThreadWatch: Sendable {
    /// What the main thread last said of itself.
    private struct State {
        var lastBeat = DispatchTime.now()
        /// What it was doing then.
        var doing = "beginning"
        var isWatching = true
    }

    /// How long the main thread may say nothing before it counts as frozen, in
    /// seconds: far longer than a slow runner keeps it busy at one go.
    static let longestSilence: TimeInterval = 15
    /// The process's exit status after a freeze: any but 0, which XCTest would
    /// take for a test host that ended of itself.
    private static let exitStatus: Int32 = 86

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// What every line this watch prints begins with.
    private let label: String
    /// The main thread, as the kernel knows it.
    private let mainThread: thread_act_t

    /// A watch over the main thread, on which it is made.
    @MainActor
    init(label: String) {
        self.label = label
        mainThread = pthread_mach_thread_np(pthread_self())
    }

    /// Starts to watch, from a thread of its own.
    func start() {
        beat()
        Thread.detachNewThread { [self] in watch() }
    }

    /// Ends the watch.
    func stop() {
        state.withLock { $0.isWatching = false }
    }

    /// Says that the main thread goes on, and what it does now, if that is new.
    func beat(_ doing: String? = nil) {
        state.withLock { state in
            state.lastBeat = .now()
            if let doing { state.doing = doing }
        }
    }

    /// Looks twice a second until the watch ends or the main thread freezes.
    private func watch() {
        while true {
            Thread.sleep(forTimeInterval: 0.5)
            let now = state.withLock { $0 }
            guard now.isWatching else { return }
            let silence = Double(DispatchTime.now().uptimeNanoseconds - now.lastBeat.uptimeNanoseconds) / 1e9
            guard silence > Self.longestSilence else { continue }
            print("\(label) FREEZE: the main thread has stood still for \(Int(silence)) s while \(now.doing)")
            for line in ThreadStacks.lines(main: mainThread) { print("\(label) \(line)") }
            fflush(stdout)
            _exit(Self.exitStatus)
        }
    }
}

/// Where this process's threads stand, read from within it.
enum ThreadStacks {
    /// The most frames read of one thread.
    private static let mostFrames = 70
    /// The start of the names SwiftUI gives its own threads.
    private static let swiftUIPrefix = "com.apple.SwiftUI"

    /// The names of the threads that have one.
    static func names() -> [String] {
        threads().compactMap(name(of:))
    }

    /// The call stacks of the main thread and of SwiftUI's own threads, the
    /// innermost call first, as lines to print.
    static func lines(main: thread_act_t) -> [String] {
        threads().flatMap { thread -> [String] in
            let name = thread == main ? "the main thread" : name(of: thread) ?? ""
            guard thread == main || name.hasPrefix(swiftUIPrefix) else { return [] }
            return ["-- \(name)"] + callStack(of: thread).enumerated().map { "\($0.offset) \(symbol(at: $0.element))" }
        }
    }

    /// Every thread of this process.
    private static func threads() -> [thread_act_t] {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        defer {
            let size = vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), size)
        }
        return Array(UnsafeBufferPointer(start: list, count: Int(count)))
    }

    /// The name a thread was given, or nil.
    private static func name(of thread: thread_act_t) -> String? {
        guard let pthread = pthread_from_mach_thread_np(thread) else { return nil }
        var characters = [CChar](repeating: 0, count: 128)
        guard pthread_getname_np(pthread, &characters, characters.count) == 0 else { return nil }
        let name = characters.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return name.isEmpty ? nil : name
    }

    /// The addresses of a thread's calls, the innermost first. The thread
    /// stands still while they are read, so nothing here takes memory
    /// meanwhile: the thread may hold the allocator's lock.
    private static func callStack(of thread: thread_act_t) -> [UInt] {
        var stack: [UInt] = []
        stack.reserveCapacity(mostFrames + 2)
        guard thread_suspend(thread) == KERN_SUCCESS else { return [] }
        defer { thread_resume(thread) }

        var registers = arm_thread_state64_t()
        var words = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &registers) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(words)) {
                thread_get_state(thread, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &words)
            }
        }
        guard read == KERN_SUCCESS else { return [] }
        stack.append(UInt(registers.__pc))
        // The innermost call may keep its way back in a register only.
        stack.append(UInt(registers.__lr))

        // Each frame begins with the address of the frame that called it, and
        // the address to go back to in there.
        var frame = UInt(registers.__fp)
        while frame != 0, stack.count < mostFrames {
            var record: (caller: UInt, back: UInt) = (0, 0)
            var size: vm_size_t = 0
            let copied = withUnsafeMutablePointer(to: &record) { pointer in
                vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: pointer)), &size)
            }
            guard copied == KERN_SUCCESS, record.back != 0, record.caller > frame || record.caller == 0 else { break }
            stack.append(record.back)
            frame = record.caller
        }
        return stack
    }

    /// The image and the function an address is in.
    private static func symbol(at address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else { return "0x" + String(address, radix: 16) }
        let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
        return "\(image) \(info.dli_sname.map { String(cString: $0) } ?? "0x" + String(address, radix: 16))"
    }
}
