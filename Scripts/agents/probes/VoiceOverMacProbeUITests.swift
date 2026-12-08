import AppKit
import XCTest

/// TL50's probe on the Mac, from a UI-testing bundle: does VoiceOver start on GitHub's macOS runner, move, and give back
/// its words, through Xcode 27's `XCUIDevice.shared.voiceOverService`? A plain program was refused every call, since only
/// a UI test runner may drive the interface ("Not authorized for performing UI testing actions", XCTDaemonErrorDomain 41,
/// in runs 47746225434 and 47756269117).
///
/// **It turns VoiceOver on**, so it is no part of TextMouth.xcodeproj: Scripts/agents/runner_voiceover_probe.py alone
/// generates its project (voiceover-mac/VoiceOverMacProbe.yml) and tests it, on a GitHub runner, for a request sent by
/// hand with `"voiceover_probe": true`. The script hands the test runner TEXTMOUTH_VOICEOVER_PROBE=1 and the path of the
/// app to launch: the Mac app it built, or TextEdit when that build failed. Without the variable the test skips at once,
/// before it launches anything; it leaves VoiceOver alone when VoiceOver is on already, by the service's word or the
/// system's; and it turns VoiceOver off in a teardown block added before VoiceOver is turned on, which runs however the
/// test ends (`turnVoiceOverOffAtTheEnd`, shared with the iPhone's probe).
///
/// Every call is written as it returns (`VoiceOverProbeRecord`), on a line that begins `VOPROBE mac-ui`, in the job's log.
/// Each call is bounded by the service's own time-outs, by the probe's budget, past which no call is made, and by the
/// 300 seconds xcodebuild allows the test (UI_TEST_ALLOWANCE in the script).
@MainActor
final class VoiceOverMacProbeUITests: XCTestCase {
    /// The variable that lets the probe turn VoiceOver on (see the class's comment).
    static let probeVariable = "TEXTMOUTH_VOICEOVER_PROBE"

    /// The variable that holds the path of the app to launch.
    static let appVariable = "TEXTMOUTH_VOICEOVER_PROBE_APP"

    /// Why the test skips without the variable.
    static let skipReason = "The VoiceOver probe turns VoiceOver on, so it is skipped unless \(probeVariable) is 1, which only "
        + "Scripts/agents/runner_voiceover_probe.py sets, on a GitHub runner, for a run sent by hand."

    /// Why the test skips when VoiceOver is on as it begins.
    static let alreadyOnReason = "VoiceOver was already on when the probe began, so the probe left it alone."

    /// How many times the test moves VoiceOver forward, as the iPhone's probe does.
    static let forwardMoves = 8

    /// The budget for calling VoiceOver, in seconds from the test's start (VoiceOverProbeRecord.budget): xcodebuild's 300
    /// seconds for the test, less the app's launch, turning VoiceOver off, and the attachments.
    static let budget: TimeInterval = 210

    /// How long the app is given to show its first window, in seconds.
    static let windowSeconds: TimeInterval = 60

    /// How many of the window's labels the record names.
    static let labelsNamed = 12

    /// VoiceOver starts, moves, and speaks on the Mac, over the first window of the app the script names: the record says
    /// what each call did and how long it took. The test fails when no call came back with words.
    func testVoiceOverStartsMovesAndSpeaksOnTheMac() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment[Self.probeVariable] == "1", Self.skipReason)
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        guard #available(macOS 27.0, *) else {
            throw XCTSkip("XCUIVoiceOverService needs macOS 27, and this Mac runs \(system).")
        }
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled || NSWorkspace.shared.isVoiceOverEnabled, Self.alreadyOnReason)
        let path = try XCTUnwrap(environment[Self.appVariable], "The script names the app to launch in \(Self.appVariable)")
        let record = VoiceOverProbeRecord(place: "mac-ui", budget: Self.budget)
        record.note("began: \(system), \(service.debugDescription); the app: \(path)")
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launch()
        let window = app.windows.firstMatch
        let shown = window.waitForExistence(timeout: Self.windowSeconds)
        XCTAssertTrue(shown, "The app showed no window:\n\(app.debugDescription)")
        record.note("the first window at \(record.elapsed) s, \"\(window.title)\"; its first labels: "
            + Self.firstLabels(of: window))
        turnVoiceOverOffAtTheEnd(service, record: record)
        record.action("enable") { try service.enable() }
        record.note("after enable: isEnabled \(service.isEnabled), "
            + "NSWorkspace.isVoiceOverEnabled \(NSWorkspace.shared.isVoiceOverEnabled)")
        record.walk(service, forwardMoves: Self.forwardMoves)
        XCTAssertTrue(record.spoke, "VoiceOver gave no words in any call:\n" + record.lines.joined(separator: "\n"))
    }

    /// The first `labelsNamed` labels of `window`'s elements, in the accessibility tree's order, depth first (the order
    /// VoiceOver moves through, unless a container orders its own), read from one snapshot.
    static func firstLabels(of window: XCUIElement) -> String {
        guard let root = try? window.snapshot() else { return "(no snapshot of the window)" }
        var labels: [String] = []
        var stack: [any XCUIElementSnapshot] = [root]
        while labels.count < labelsNamed, let snapshot = stack.popLast() {
            if !snapshot.label.isEmpty { labels.append(snapshot.label) }
            // Pushed last child first, so the first child is read next.
            stack.append(contentsOf: snapshot.children.reversed())
        }
        return labels.joined(separator: " | ")
    }
}
