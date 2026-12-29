import Foundation
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Exercise the same dispatcher and streams as Terminal, entirely in process.
final class TMouthTests: XCTestCase {
    /// The captured bytes and exit status of one invocation.
    private struct Result {
        var status: Int32 = 0
        var bytes = Data()
        var error = ""
        var text: String { String(decoding: bytes, as: UTF8.self) }
    }

    /// No process-wide redirection. Several calls may use the same fixture.
    private func call(_ arguments: [String]) -> Result {
        var result = Result()
        let command = TMouth(output: { result.bytes.append($0) }, diagnostic: { result.error += $0 })
        let status = command.run(arguments)
        result.status = status
        return result
    }

    /// The app path must never consult arguments, a bundle or preferences.
    func testLaunchMatchesOnlyTheExactTerminalName() throws {
        for name in ["tmouth", "./tmouth", "/usr/local/bin/tmouth"] {
            XCTAssertTrue(name.withCString(TextMouthEntry.isCommand))
        }
        for name in ["", "TextMouth", "TMouth", "notmouth", "tmouth/", "tmouth.txt", "/tmp/tmouth/TextMouth"] {
            XCTAssertFalse(name.withCString(TextMouthEntry.isCommand))
        }
        let executable = try XCTUnwrap(Bundle.main.executableURL)
        let link = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("tmouth")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)
        let path = try XCTUnwrap(try link.path.withCString(TextMouthEntry.restartPath))
        XCTAssertEqual(path, executable.resolvingSymlinksInPath().path)
        XCTAssertNil(try path.withCString(TextMouthEntry.restartPath))
    }

    /// Time only the extra work at a GUI launch. No clock or service call
    /// inside the loop, and no fragile threshold on a shared runner.
    func testReportMicrosecondsOfOrdinaryLaunchDecision() {
        let runs = 100_000
        let start = DispatchTime.now()
        var commands = 0
        for _ in 0..<runs {
            if let name = CommandLine.unsafeArgv.pointee, TextMouthEntry.isCommand(name) { commands += 1 }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds
        XCTAssertEqual(commands, 0)
        print("tmouth launch decision, microseconds per call: \(Double(elapsed) / Double(runs) / 1_000)")
    }

    /// Failure is a single localized sentence, never a usage dump or an
    /// echo of a file name, an escape sequence or an accidental secret.
    func testHelpUsesOutputAndBadSyntaxOnlyUsesStandardError() throws {
        let help = call(["--help"])
        XCTAssertEqual(help.status, 0)
        XCTAssertEqual(help.error, "")
        XCTAssertTrue(help.text.contains("TextMouth"))
        for invalid in [["no-such-command"], ["--password", "keep private"], ["--data-dir"], ["help", "--json"],
                        ["help", "--help", "--help"], ["help", "\u{1b}[31m\nanother line"]] {
            let failed = call(invalid)
            XCTAssertEqual(failed.status, 2)
            XCTAssertTrue(failed.bytes.isEmpty)
            XCTAssertEqual(failed.error, "Check the command with tmouth --help.\n")
        }
        let french = InterfaceLanguage.$scopedLanguage.withValue("fr") { call(["--help"]) }
        XCTAssertNotEqual(french.text, help.text)
        XCTAssertEqual(try TMouth.Request(["read", "--", "-file"]).words, ["-file"])
    }
}
