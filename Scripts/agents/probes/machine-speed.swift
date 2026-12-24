// How fast a Mac is, for comparing GitHub's hosted Macs with a developer's own.
//
// Each test does a fixed amount of work, so its time alone tells the speed. Every test runs once in each round, and the rounds repeat, so that a moment
// in which the Mac is busy with something else can't spoil one test alone. The best time is the fairest figure on a Mac that is in use; the median
// shows how much its other work slowed it.
//
//   swiftc -O machine-speed.swift -o machine-speed && ./machine-speed [ROUNDS]
//
// Prints one line of JSON at the end, after "SPEED ", for a script to read. On GitHub it is the "speed" part of a shared list
// (Scripts/agents/shared_list.py).

import CryptoKit
import Dispatch
import Foundation

// MARK: - The work

/// Keeps the compiler from leaving out work whose result nobody reads.
@inline(never) func keep<T>(_ value: T) { withExtendedLifetime(value) {} }

/// Whole numbers and branches: how many steps the Collatz sequences of the first `count` numbers take together.
@inline(never) func collatz(_ count: Int) -> Int {
    var steps = 0
    for start in 1...count {
        var number = start
        while number != 1 {
            number = number & 1 == 0 ? number >> 1 : 3 &* number &+ 1
            steps &+= 1
        }
    }
    return steps
}

/// Numbers with fractions: multiplies two square matrices the plain way.
@inline(never) func matrices(_ size: Int) -> Double {
    let left = (0..<size * size).map { Double($0 % 97) * 0.5 }, right = (0..<size * size).map { Double($0 % 89) * 0.25 }
    var product = [Double](repeating: 0, count: size * size)
    for row in 0..<size {
        for middle in 0..<size {
            let factor = left[row * size + middle]
            for column in 0..<size { product[row * size + column] += factor * right[middle * size + column] }
        }
    }
    return product[size + 1]
}

/// Text, as the app handles it: splits a long text into words, counts them in a dictionary and sorts the counts.
@inline(never) func words(_ repeats: Int) -> Int {
    let text = String(repeating: "The clerk read the timetable aloud, and the ferry left the pier — twice — before anyone counted. ", count: repeats)
    var counts: [String: Int] = [:]
    for word in text.split(whereSeparator: { !$0.isLetter }) { counts[word.lowercased(), default: 0] += 1 }
    return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.first?.value ?? 0
}

/// Memory: copies a block of 256 MB `times` times. The block changes before each copy and a byte of each is read, or the compiler would copy only once.
@inline(never) func copies(_ times: Int) -> Int {
    let size = 256 << 20
    let source = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
    let target = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
    defer { source.deallocate(); target.deallocate() }
    memset(source, 7, size)
    var sum = 0
    for time in 0..<times {
        let place = time &* 7_919_993 % size
        source.storeBytes(of: UInt8(truncatingIfNeeded: time), toByteOffset: place, as: UInt8.self)
        memcpy(target, source, size)
        sum += Int(target.load(fromByteOffset: size - 1 - place, as: UInt8.self)) + Int(target.load(fromByteOffset: place, as: UInt8.self))
    }
    return sum
}

/// All cores at once: the whole-number work in 32 equal parts, which the system deals out.
@inline(never) func allCores(_ count: Int) {
    DispatchQueue.concurrentPerform(iterations: 32) { _ in keep(collatz(count)) }
}

/// The disk: writes 128 MB until the disk itself has them, then makes, reads and removes 1,000 small files in `folder`.
func disk(in folder: URL) throws {
    let large = folder.appendingPathComponent("large")
    guard FileManager.default.createFile(atPath: large.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    let handle = try FileHandle(forWritingTo: large)
    let block = Data(repeating: 5, count: 8 << 20)
    for _ in 0..<16 { try handle.write(contentsOf: block) }
    _ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
    try handle.close()
    try FileManager.default.removeItem(at: large)
    let small = Data(repeating: 6, count: 4096)
    for number in 0..<1000 { try small.write(to: folder.appendingPathComponent("small-\(number)")) }
    for number in 0..<1000 {
        let file = folder.appendingPathComponent("small-\(number)")
        keep(try Data(contentsOf: file))
        try FileManager.default.removeItem(at: file)
    }
}

/// Starting programs, of which a build and a test run start many: runs `true` 500 times, one after another. By posix_spawn, since Foundation's
/// Process waits longer for each end than the program takes.
func programs() throws {
    let path = "/usr/bin/true"
    for _ in 0..<500 {
        var identifier: pid_t = 0, status: Int32 = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { free(arguments[0]) }
        guard posix_spawn(&identifier, path, nil, nil, &arguments, environ) == 0 else { throw CocoaError(.executableLoad) }
        waitpid(identifier, &status, 0)
    }
}

/// Checksums, which processors do in circuits of their own: 128 MB, `times` times.
@inline(never) func checksums(_ times: Int) {
    let data = Data(repeating: 9, count: 128 << 20)
    for _ in 0..<times { keep(SHA512.hash(data: data)) }
}

/// The Swift compiler: compiles `source` with optimization, as the tests' builds do for thousands of files.
func compile(_ source: String, in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["swiftc", "-O", source, "-o", folder.appendingPathComponent("compiled").path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
}

// MARK: - Measuring

/// A value of the system by its name, such as the processor's.
func system(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
}

let rounds = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 5
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("machine-speed-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
// The file itself is what gets compiled, so it lies beside the program under the name it was compiled from.
let source = ProcessInfo.processInfo.environment["MACHINE_SPEED_SOURCE"] ?? #filePath

let tests: [(name: String, work: () throws -> Void)] = [
    ("whole numbers, one core", { keep(collatz(17_000_000)) }),
    ("fractions, one core", { keep(matrices(1500)) }),
    ("text, one core", { keep(words(350_000)) }),
    ("checksums, one core", { checksums(20) }),
    ("whole numbers, all cores", { allCores(3_400_000) }),
    ("memory", { keep(copies(120)) }),
    ("disk", { try disk(in: folder) }),
    ("starting 500 programs", { try programs() }),
    ("compiling Swift 2 times", { for _ in 0..<2 { try compile(source, in: folder) } }),
]

var times = [[Double]](repeating: [], count: tests.count)
for _ in 0..<rounds {
    for (index, test) in tests.enumerated() {
        let begin = DispatchTime.now().uptimeNanoseconds
        try test.work()
        times[index].append(Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e9)
    }
}
try FileManager.default.removeItem(at: folder)

var results: [String: [Double]] = [:]
for (test, seconds) in zip(tests, times) {
    let sorted = seconds.sorted()
    results[test.name] = sorted.map { ($0 * 1000).rounded() / 1000 }
    print("\(test.name): best \(String(format: "%.2f", sorted[0])) s, median \(String(format: "%.2f", sorted[sorted.count / 2])) s")
}
var load = [0.0, 0.0, 0.0]
getloadavg(&load, 3)
let report: [String: Any] = ["processor": system("machdep.cpu.brand_string"), "cores": ProcessInfo.processInfo.activeProcessorCount,
                             "memoryGB": Double(ProcessInfo.processInfo.physicalMemory) / Double(1 << 30), "rounds": rounds,
                             "system": ProcessInfo.processInfo.operatingSystemVersionString, "loadAtEnd": load[0], "seconds": results]
print("SPEED " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
