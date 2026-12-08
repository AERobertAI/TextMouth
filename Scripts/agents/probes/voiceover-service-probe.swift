// voiceover-service-probe.swift: can a plain program, outside any test runner, drive VoiceOver on this Mac through Xcode
// 27's XCUIAutomation (`XCUIDevice.shared.voiceOverService`), and does VoiceOver give back its words there (TL50)?
//
// Usage: voiceover-service-probe
// Compiled with TextMouthiOSUITests/VoiceOverProbeRecord.swift and run only by Scripts/agents/runner_voiceover_probe.py,
// on a GitHub runner, for a request sent by hand with "voiceover_probe": true, under a time limit, after it has opened a text
// file in TextEdit for VoiceOver to read. The program turns VoiceOver on, so it refuses to run anywhere else: it does nothing
// unless TEXTMOUTH_VOICEOVER_PROBE is 1 and GITHUB_ACTIONS is "true", and it leaves VoiceOver alone when VoiceOver is on
// already. It turns VoiceOver on, walks it as the iPhone's probe does (eight moves forward, the current speech, and one move
// backward, in, and out), and turns it off, writing a line that begins "VOPROBE mac" for each call: its time, and VoiceOver's
// words or the error. Nothing is clicked or typed. Its exit status: 0 when VoiceOver spoke, 1 when it gave no words, 2 or 3
// when it refused.
import AppKit
import XCUIAutomation

/// The Mac's VoiceOver probe (see the file's comment).
@main
struct VoiceOverServiceProbe {
    /// The variable that lets the program turn VoiceOver on: runner_voiceover_probe.py alone sets it.
    static let probeVariable = "TEXTMOUTH_VOICEOVER_PROBE"

    /// How many times VoiceOver is moved forward, as on the iPhone.
    static let forwardMoves = 8

    /// The program's budget for calling VoiceOver, in seconds from its start: the 240 seconds runner_voiceover_probe.py
    /// allows it, less the time turning VoiceOver off may take.
    static let budget: TimeInterval = 150

    /// Checks the guards, then turns VoiceOver on, walks it, and turns it off, writing a line for each call.
    @MainActor
    static func main() {
        let record = VoiceOverProbeRecord(place: "mac", budget: budget)
        let environment = ProcessInfo.processInfo.environment
        guard environment[probeVariable] == "1", environment["GITHUB_ACTIONS"] == "true" else {
            record.note("refused: \(probeVariable) is not 1 or GITHUB_ACTIONS is not \"true\" here, so VoiceOver was not touched")
            exit(2)
        }
        guard !NSWorkspace.shared.isVoiceOverEnabled else {
            record.note("refused: VoiceOver was already on (NSWorkspace.isVoiceOverEnabled), so it was left alone")
            exit(3)
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
        let service = XCUIDevice.shared.voiceOverService
        record.note("began: \(ProcessInfo.processInfo.operatingSystemVersionString), frontmost app \(frontmost), \(service.debugDescription)")
        guard !service.isEnabled else {
            record.note("refused: the service says VoiceOver is on already, so it was left alone")
            exit(3)
        }
        record.action("enable") { try service.enable() }
        record.note("after enable: isEnabled \(service.isEnabled), NSWorkspace.isVoiceOverEnabled \(NSWorkspace.shared.isVoiceOverEnabled)")
        record.walk(service, forwardMoves: forwardMoves)
        record.action("disable", ignoringBudget: true) { try service.disable() }
        record.note("after disable: isEnabled \(service.isEnabled), NSWorkspace.isVoiceOverEnabled \(NSWorkspace.shared.isVoiceOverEnabled); total \(record.elapsed) s")
        exit(record.spoke ? 0 : 1)
    }
}
