import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The working folders (`WorkingFolder`) and the launch sweep for what a
/// force-quit or a crash leaves of them, those of an earlier TextMouth's
/// textutil conversions among them. Everything runs in a sandbox root of the
/// test's own, never in the real temporary directory.
final class WorkingFolderSweepTests: XCTestCase {

    private let uuid = "6F1C2B7E-0C55-4B1B-9D5F-0A1B2C3D4E5F"
    private let hour: TimeInterval = 3600
    /// The folder the sweep looks in: its own, new for every test.
    private var sandbox = URL(fileURLWithPath: "/var/empty", isDirectory: true)  // replaced in setUp

    override func setUpWithError() throws {
        sandbox = try makeSandboxDirectory("WorkingFolderSweep")
    }

    /// Makes `name` in the sandbox, `age` seconds old: a folder holding one
    /// hidden file, or a file.
    private func make(_ name: String, isFolder: Bool = true, age: TimeInterval, now: Date) throws -> URL {
        let url = sandbox.appendingPathComponent(name, isDirectory: isFolder)
        if isFolder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url.appendingPathComponent(".hidden"))
        } else {
            try Data("x".utf8).write(to: url)
        }
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - The Folder

    func testAWorkingFolderIsMadeInTheBoundRootAndRemovedAfterwards() throws {
        let made = try WorkingFolder.$root.withValue(sandbox) {
            try WorkingFolder.beside(sandbox.appendingPathComponent("book.brf")) { folder -> URL in
                XCTAssertTrue(exists(folder))
                return folder
            }
        }
        XCTAssertTrue(made.lastPathComponent.hasPrefix(WorkingFolder.namePrefix), made.lastPathComponent)
        XCTAssertTrue(OrphanedConversionSweep.isWorkingFolderName(made.lastPathComponent))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sandbox.path), [])
    }

    // MARK: - The Sweep

    /// Both names are swept when old: today's, and the one of an earlier
    /// version, whose leftovers are still on a listener's disk.
    func testOldWorkingFoldersOfBothNamesAreRemoved() throws {
        let now = Date()
        let current = try make("TextMouth-work-\(uuid)", age: hour + 60, now: now)
        let earlier = try make("TextMouth-textutil-\(uuid)", age: 30 * hour, now: now)
        XCTAssertEqual(OrphanedConversionSweep.sweepWorkingFolders(in: sandbox, now: now), 2)
        XCTAssertFalse(exists(current))
        XCTAssertFalse(exists(earlier))
    }

    func testAFreshWorkingFolderIsKept() throws {
        let now = Date()
        let justUnder = try make("TextMouth-work-\(uuid)", age: hour - 60, now: now)
        let fresh = try make("TextMouth-textutil-\(UUID().uuidString)", age: 5, now: now)
        XCTAssertEqual(OrphanedConversionSweep.sweepWorkingFolders(in: sandbox, now: now), 0)
        XCTAssertTrue(exists(justUnder))
        XCTAssertTrue(exists(fresh))
    }

    func testAnythingElseIsKept() throws {
        let now = Date()
        let names = [
            "Documents", "work-\(uuid)", "TextMouth-work-", "TextMouth-work-not-a-uuid",
            "TextMouth-work-\(uuid)-copy", "TextMouth-afconvert-\(uuid)", "textmouth-work-\(uuid)x",
        ]
        let kept = try names.map { try make($0, age: 10 * hour, now: now) }
        let file = try make("TextMouth-work-\(uuid)", isFolder: false, age: 10 * hour, now: now)
        // A link with a folder's name, to an old folder without one.
        let target = try make("Elsewhere", age: 10 * hour, now: now)
        let link = sandbox.appendingPathComponent("TextMouth-textutil-\(uuid)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertEqual(OrphanedConversionSweep.sweepWorkingFolders(in: sandbox, now: now), 0)
        for url in kept + [file, target] { XCTAssertTrue(exists(url), url.lastPathComponent) }
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }

    func testAMissingRootRemovesNothing() {
        let missing = sandbox.appendingPathComponent("not-there", isDirectory: true)
        XCTAssertEqual(OrphanedConversionSweep.sweepWorkingFolders(in: missing), 0)
    }

    // MARK: - At Launch

    func testSweepingInTheBackgroundDoesNothingInTheTestHost() throws {
        // The default for isHostedTest is the real runtime's, true here.
        XCTAssertTrue(TextMouthRuntime.current.isHostedTest)
        let old = try make("TextMouth-work-\(uuid)", age: 10 * hour, now: Date())
        let ran = expectation(description: "the sweep ran")
        ran.isInverted = true
        OrphanedConversionSweep.sweepWorkingFoldersInBackground(root: sandbox, completion: { ran.fulfill() })
        wait(for: [ran], timeout: 0.3)
        XCTAssertTrue(exists(old))
    }

    func testOutsideAHostedTestTheBackgroundSweepRemovesTheOldFolders() throws {
        let now = Date()
        let old = try make("TextMouth-work-\(uuid)", age: 10 * hour, now: now)
        let fresh = try make("TextMouth-work-\(UUID().uuidString)", age: 5, now: now)
        let finished = expectation(description: "finished")
        OrphanedConversionSweep.sweepWorkingFoldersInBackground(
            isHostedTest: false, root: sandbox, now: { now }, completion: { finished.fulfill() })
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(fresh))
    }

    func testTheLogLineNamesTheCount() {
        XCTAssertEqual(
            OrphanedConversionSweep.workingFolderLogLine(removedFolderCount: 3),
            "WORKING_FOLDERS_SWEPT: removed 3 old working folder(s)")
    }
}
