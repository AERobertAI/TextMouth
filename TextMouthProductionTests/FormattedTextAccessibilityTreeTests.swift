import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What an accessibility client, as VoiceOver is one, finds in the formatted
/// Book content (FR78): a web area named "Book content", headings with
/// their levels, each paragraph's text, a picture's figure, page breaks
/// named for their pages, and the controls that follow the text in the
/// window after the web area.
///
/// Nothing here turns VoiceOver on, moves it, or reads what it says: the
/// tree is read through the accessibility server, in a window that never
/// shows. WebKit builds its tree in its own process and only once a client
/// has asked, so the test asks, waits, and asks again.
@MainActor
final class FormattedTextAccessibilityTreeTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    /// The formatted text over a stand-in for the playback controls: a group
    /// with the controls' own label, placed after the text as the reader
    /// window places the controls.
    private struct TextOverControls: View {
        let coordinator: FormattedTextCoordinator

        var body: some View {
            VStack(spacing: 0) {
                FormattedTextView(coordinator: coordinator)
                Text(verbatim: "Controls")
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(PlaybackControlsWording.groupLabel)
            }
            .frame(width: 700, height: 500)
        }
    }

    /// The tree of the sample chapter: the web area's name and kind, the
    /// headings' levels, the paragraphs' texts, the figure, and the page
    /// breaks. The line `FORMATTED_AX elements=N` says how much of the tree
    /// this test host shows. A host WebKit does not answer, one without the
    /// Accessibility permission, skips (`skipUnlessTrustedAccessibilityClient`);
    /// in one it answers, a tree with no web area fails. GitHub's runner
    /// showed none (train 1207-1453), so the class is left out there
    /// (`Scripts/agents/runner-skips.conf`).
    func testTheTreeHoldsTheWebAreaItsHeadingsParagraphsAndPageBreaks() async throws {
        try skipUnlessTrustedAccessibilityClient()
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        // The web view moves from the host's bare window into the layout.
        host.window.contentView = NSView()
        let hosted = hostOffscreen(TextOverControls(coordinator: host.coordinator), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        guard await host.load(ReaderSpokenPlace(chapterIndex: 0, offset: sample.mark("second").lowerBound)) else { return }

        let began = Date()
        var elements: [ClientControl] = []
        let appeared = await host.wait(20) {
            elements = self.clientElements(in: hosted.hostingView)
            return elements.contains { $0.role == "AXWebArea" }
        }
        let webAreas = elements.filter { $0.role == "AXWebArea" }
        print("FORMATTED_AX elements=\(elements.count) webAreas=\(webAreas.count) seconds=\(String(format: "%.1f", Date().timeIntervalSince(began)))")
        XCTAssertTrue(appeared, "No web area among \(elements.count) elements, though this test host holds the Accessibility permission")
        guard let webArea = webAreas.first else { return }

        XCTAssertEqual(webAreas.count, 1)
        XCTAssertEqual(webArea.label, "Book content")
        XCTAssertEqual(webArea.roleDescription, "HTML content")

        // Headings, with their levels as their values.
        XCTAssertEqual(elements.filter { $0.role == "AXHeading" }.map(\.value), ["1", "2"])

        // Every block's words, once each, in reading order.
        let words = elements.filter { $0.role == "AXStaticText" }.map(\.value)
        let expected = ["Chapter One", "First paragraph with a line", "A picture of a boat.", "Text right after the picture.",
                        "THIS word and goes on.", "Intro line.", "Section Two", "Body after the heading.", "Last paragraph."]
        var from = words.startIndex
        for start in expected {
            guard let found = words[from...].firstIndex(where: { $0.hasPrefix(start) }) else {
                XCTFail("No text beginning “\(start)” after the ones before it, in \(words.map { $0.prefix(24) })")
                continue
            }
            from = words.index(after: found)
            XCTAssertEqual(words.filter { $0.hasPrefix(start) }.count, 1, "“\(start)” is in the tree more than once")
        }

        // The picture's figure, and the two page breaks by their pages' names.
        XCTAssertTrue(elements.contains { $0.roleDescription == "figure" }, "no figure")
        let pageBreaks = elements.filter { $0.roleDescription == "page break" }
        XCTAssertEqual(pageBreaks.map(\.label), ["Page 12", "Page xiii"])
        // A page break's number for the eye is hidden from the tree.
        XCTAssertFalse(words.contains("12") || words.contains("xiii"), "a page break's visible number is read: \(words)")

        // The controls come after the web area and all its text, where this
        // host shows SwiftUI's own elements (GitHub's runner shows none).
        let webIndex = elements.firstIndex { $0.role == "AXWebArea" }
        let controlsIndex = elements.firstIndex { $0.label == PlaybackControlsWording.groupLabel }
        if let webIndex, let controlsIndex {
            XCTAssertLessThan(webIndex, controlsIndex, "the playback controls come before Book content")
            let lastText = elements.lastIndex { $0.role == "AXStaticText" && $0.value.hasPrefix("Last paragraph.") }
            XCTAssertLessThan(lastText ?? Int.max, controlsIndex, "the controls come before the text's end")
        } else {
            print("FORMATTED_AX controls=absent (this host shows no SwiftUI elements, so the order was not checked)")
        }
    }
}
