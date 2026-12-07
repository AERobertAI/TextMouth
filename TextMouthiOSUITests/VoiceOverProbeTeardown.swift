import XCTest

extension XCTestCase {
    /// Turns VoiceOver off when the test ends, however it ends, then keeps the probe's record: its lines and a screenshot of
    /// the screen, attached and kept always (a job uploads its result bundle only when it fails, and its log keeps the lines
    /// in any case). Called before VoiceOver is turned on, so that no test can leave it on; turning it off is never left
    /// out for the record's budget.
    ///
    /// The VoiceOver probe's tests share it on both platforms: VoiceOverProbeUITests on the iPhone and
    /// VoiceOverMacProbeUITests on the Mac (TL50). The attachments go through an activity, so the block holds no test case.
    @available(iOS 27.0, macOS 27.0, *)
    @MainActor
    func turnVoiceOverOffAtTheEnd(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) {
        addTeardownBlock {
            record.action("disable", ignoringBudget: true) { try service.disable() }
            record.note("after disable: isEnabled \(service.isEnabled); total \(record.elapsed) s")
            XCTContext.runActivity(named: "VoiceOver probe: the record (\(record.place))") { activity in
                let lines = XCTAttachment(string: record.lines.joined(separator: "\n"))
                lines.name = "VoiceOver probe: every call (\(record.place))"
                lines.lifetime = .keepAlways
                activity.add(lines)
                let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screen.name = "VoiceOver probe: the screen at the end (\(record.place))"
                screen.lifetime = .keepAlways
                activity.add(screen)
            }
        }
    }
}
