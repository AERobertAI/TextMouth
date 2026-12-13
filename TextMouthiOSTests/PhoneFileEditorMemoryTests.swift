import Darwin
import UIKit
import XCTest
@testable import TextMouth

/// How much memory the editor's text view holds for a large text, and how
/// long it takes to show one (FR84): the evidence the editor's limit and its
/// choice of text system stand on (`PhoneFileEditorLimits`).
///
/// A book's text can be megabytes long, and iOS ends an app past a memory
/// limit it does not publish, so the editor refuses a text past a limit
/// before it shows it. That limit, and whether the text view lays its text
/// out with TextKit 2 or TextKit 1, must be measured, not guessed, and
/// measured where this is safe: on GitHub's simulator, never on the
/// development Mac. The very text view the editor shows
/// (`PhoneEditorTextView.make`) is made in a window for each text system
/// and each size, laid out, scrolled to its end, where every line before it
/// has had to be placed or estimated, and read back as Save reads it, while
/// a thread samples the process's physical footprint. The peak above where
/// it began, and the seconds it took, go to the test's log, one line each:
/// `PHONE_EDITOR_PEAK textkit=2 text=… peak=… factor=… seconds=…`.
///
/// **The log is what the test is for.** The test fails only when the text
/// view the editor uses holds more than the editor's budget for the largest
/// text it opens (`PhoneFileEditorLimits.memoryBudgetBytes`); the seconds
/// are logged and never failed on, since a runner's speed varies. Whoever
/// reads the lines sets the limit and the text system from them.
///
/// Nothing here types, plays, or speaks, and nothing is written to disk.
@MainActor
final class PhoneFileEditorMemoryTests: XCTestCase {
    /// One measurement: the most the footprint rose, and how long the text
    /// took to show, scroll through, and read back.
    private struct Measurement {
        let peak: UInt64
        let seconds: Double
    }

    /// The sizes measured, in bytes of UTF-8: a filled interface text (about
    /// 2 MB, `InterfaceTextOverridesFile.largestSize`'s note), and the
    /// largest text the editor opens.
    private var sizes: [Int] {
        [2 << 20, PhoneFileEditorLimits.largestTextBytes]
    }

    /// Each text system's peak at each size is written to the log; the
    /// test fails only when the one the editor uses is over its budget at
    /// the largest text it opens.
    func testTheEditorsTextViewHoldsItsLargestTextWithinTheBudget() throws {
        try TestMachine.skipUnlessGitHubRunner("it fills hundreds of megabytes of memory")
        var lines: [String] = []
        var peakOfTheEditorsOwn: UInt64?
        for size in sizes {
            let text = Self.prose(about: size)
            for usesTextKit2 in [true, false] {
                let measured = measure(text, usingTextKit2: usesTextKit2)
                let factor = Double(measured.peak) / Double(text.utf8.count)
                let line = "PHONE_EDITOR_PEAK textkit=\(usesTextKit2 ? 2 : 1) text=\(text.utf8.count) peak=\(measured.peak) "
                    + "factor=\(String(format: "%.2f", factor)) seconds=\(String(format: "%.2f", measured.seconds))"
                lines.append(line)
                // Into the test's log, where a train's run keeps it.
                NSLog("%@", line)
                if size == PhoneFileEditorLimits.largestTextBytes, usesTextKit2 == PhoneFileEditorLimits.usesTextKit2 {
                    peakOfTheEditorsOwn = measured.peak
                }
            }
        }
        let peak = try XCTUnwrap(peakOfTheEditorsOwn, "the editor's own text view was never measured")
        XCTAssertLessThanOrEqual(
            peak, PhoneFileEditorLimits.memoryBudgetBytes,
            "The editor's text view holds \(peak) bytes for its largest text, past its budget: lower "
                + "PhoneFileEditorLimits.largestTextBytes, or use the other text system if it holds less. All: \(lines.joined(separator: "; "))"
        )
    }

    /// Shows `text` in the editor's text view, in a window the size of a
    /// phone's screen, scrolls to its end, and reads it back, and returns
    /// the most physical memory the process held above what it held as this
    /// began, with the seconds it took.
    private func measure(_ text: String, usingTextKit2: Bool) -> Measurement {
        // What the fixture and earlier measurements left free goes back to the system, so each peak is measured from
        // where this one began.
        malloc_zone_pressure_relief(nil, 0)
        let sampler = FootprintSampler()
        sampler.start()
        let began = ProcessInfo.processInfo.systemUptime
        autoreleasepool {
            // In a window of the test host's scene, as the editor's is; in a plain view when the host has no scene.
            let window = Self.makeWindow()
            let host: UIView = window ?? UIView(frame: Self.screen)
            let view = PhoneEditorTextView.make(text: text, usingTextKit2: usingTextKit2)
            view.frame = host.bounds
            host.addSubview(view)
            window?.isHidden = false
            view.layoutIfNeeded()
            // The end of the text, as a person reaches it: every line before it is placed or estimated on the way.
            let length = (text as NSString).length
            view.scrollRangeToVisible(NSRange(location: max(0, length - 1), length: min(1, length)))
            view.layoutIfNeeded()
            // Save reads the whole text back from the view.
            XCTAssertEqual(view.text.utf8.count, text.utf8.count, "the text view gave back another text")
            window?.isHidden = true
        }
        let seconds = ProcessInfo.processInfo.systemUptime - began
        return Measurement(peak: sampler.stop(), seconds: seconds)
    }

    /// The size of a phone's screen, in points, which the text view is given.
    private static let screen = CGRect(x: 0, y: 0, width: 390, height: 844)

    /// A window the size of a phone's screen in the test host's scene, never
    /// made key; nil when the host has no window scene.
    private static func makeWindow() -> UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.frame = screen
        return window
    }

    /// A content.md of about `bytes` bytes: chapters of forty paragraphs of
    /// prose under their markers and headings, as a long book's text is.
    private static func prose(about bytes: Int) -> String {
        var text = ""
        text.reserveCapacity(bytes + 8_192)
        var chapter = 0
        while text.utf8.count < bytes {
            chapter += 1
            text += "<!-- chapter: Chapter \(chapter) -->\n# Chapter \(chapter)\n\n"
            for paragraph in 0..<40 {
                text += "The pilot boat ties up at the slip while the harbour master reads the day's \(paragraph) notices aloud; berths 4 and 5 stay shut till noon, and the gulls argue over the net shed. Nobody at the quay remembers a quieter morning, though the older hands say the tide was late.\n\n"
            }
        }
        return text
    }
}
