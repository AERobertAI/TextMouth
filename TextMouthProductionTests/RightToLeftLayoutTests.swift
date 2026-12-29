import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Right-to-left layout, controls, directions, and bidi isolation tests (Q18).
@MainActor
final class RightToLeftLayoutTests: XCTestCase {
    // MARK: - Helpers

    /// Finds the first descendant view of `root` matching `T`.
    private func firstDescendant<T: NSView>(of type: T.Type, in root: NSView) -> T? {
        var stack: [NSView] = [root]
        while let current = stack.popLast() {
            if let match = current as? T { return match }
            stack.append(contentsOf: current.subviews.reversed())
        }
        return nil
    }

    /// Creates a synthetic keyDown event for the given macOS virtual key code.
    private func keyDownEvent(keyCode: UInt16) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: keyCode
            ),
            "Could not build keyDown event for keyCode \(keyCode)"
        )
    }

    // MARK: - HintedSlider / SteppedSlider

    /// Hosting `HintedSlider` in a right-to-left environment sets the AppKit
    /// slider's `userInterfaceLayoutDirection` to `.rightToLeft`, and keeps
    /// `.leftToRight` in a left-to-right environment.
    func testHintedSliderFollowsLayoutDirection() throws {
        for (direction, expected) in [
            (LayoutDirection.rightToLeft, NSUserInterfaceLayoutDirection.rightToLeft),
            (LayoutDirection.leftToRight, NSUserInterfaceLayoutDirection.leftToRight),
        ] {
            var value = 1.0
            let binding = Binding(get: { value }, set: { value = $0 })
            let view = HintedSlider(
                value: binding,
                range: 0.5...2.0,
                step: 0.1,
                label: "Speed",
                spokenValue: "1.0x",
                hint: "Adjusts speed"
            )
            .environment(\.layoutDirection, direction)

            let controller = NSHostingController(rootView: view)
            _ = controller.sizeThatFits(in: NSSize(width: 240, height: 32))
            controller.view.layoutSubtreeIfNeeded()

            let slider = try XCTUnwrap(
                firstDescendant(of: SteppedSlider.self, in: controller.view),
                "Expected a SteppedSlider inside HintedSlider for \(direction)"
            )
            XCTAssertEqual(slider.userInterfaceLayoutDirection, expected)
        }
    }

    /// In right-to-left layout, Left Arrow moves toward the visual max (increments)
    /// and Right Arrow moves toward the visual min (decrements), while Up still
    /// increments, Down still decrements, and VoiceOver increment/decrement stay unchanged.
    func testSteppedSliderHorizontalArrowKeysMirrorInRTL() throws {
        let rtl = SteppedSlider(value: 1.0, minValue: 0.5, maxValue: 2.0, target: nil, action: nil)
        rtl.step = 0.25
        rtl.userInterfaceLayoutDirection = .rightToLeft

        // Left Arrow (123) increments in RTL.
        rtl.keyDown(with: try keyDownEvent(keyCode: 123))
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        // Right Arrow (124) decrements in RTL.
        rtl.keyDown(with: try keyDownEvent(keyCode: 124))
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)
        // Up Arrow (126) still increments, Down Arrow (125) still decrements.
        rtl.keyDown(with: try keyDownEvent(keyCode: 126))
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        rtl.keyDown(with: try keyDownEvent(keyCode: 125))
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)
        // VoiceOver increment/decrement stay logical (+1 / -1).
        XCTAssertTrue(rtl.accessibilityPerformIncrement())
        XCTAssertEqual(rtl.doubleValue, 1.25, accuracy: 0.0001)
        XCTAssertTrue(rtl.accessibilityPerformDecrement())
        XCTAssertEqual(rtl.doubleValue, 1.0, accuracy: 0.0001)

        // Contrast with LTR: Right Arrow increments, Left Arrow decrements.
        let ltr = SteppedSlider(value: 1.0, minValue: 0.5, maxValue: 2.0, target: nil, action: nil)
        ltr.step = 0.25
        ltr.userInterfaceLayoutDirection = .leftToRight
        ltr.keyDown(with: try keyDownEvent(keyCode: 124))
        XCTAssertEqual(ltr.doubleValue, 1.25, accuracy: 0.0001)
        ltr.keyDown(with: try keyDownEvent(keyCode: 123))
        XCTAssertEqual(ltr.doubleValue, 1.0, accuracy: 0.0001)
    }

    // MARK: - Keyboard Shortcut Text

    /// Shortcut display strings keep neutral modifier and arrow symbols in
    /// left-to-right order inside right-to-left interfaces via LRI/PDI, while
    /// English stays unchanged.
    func testKeyBindingDisplayStringIsolatesChordInRTL() {
        let arrow = KeyBinding(key: "rightArrow", command: true)
        let bracket = KeyBinding(key: "[", command: true)
        let full = KeyBinding(key: "b", command: true, option: true, shift: true, control: true)
        let doublePress = KeyBinding(key: "i", command: true, isDoublePress: true)

        XCTAssertEqual(arrow.displayString, "\u{2318}\u{2192}")
        XCTAssertEqual(bracket.displayString, "\u{2318}[")
        XCTAssertEqual(full.displayString, "\u{2303}\u{2325}\u{21E7}\u{2318}B")
        XCTAssertEqual(doublePress.displayString, "\u{2318}I twice")

        for language in ["ar", "he", "fa", "ur"] {
            InterfaceLanguage.$scopedLanguage.withValue(language) {
                XCTAssertEqual(arrow.displayString, "\u{2066}\u{2318}\u{2192}\u{2069}", language)
                XCTAssertEqual(bracket.displayString, "\u{2066}\u{2318}[\u{2069}", language)
                XCTAssertEqual(full.displayString, "\u{2066}\u{2303}\u{2325}\u{21E7}\u{2318}B\u{2069}", language)
                XCTAssertTrue(doublePress.displayString.contains("\u{2066}\u{2318}I\u{2069}"), "\(language): \(doublePress.displayString)")
            }
        }
    }

    // MARK: - Directional SF Symbols

    /// Breadcrumb separator, substitution arrow, and paragraph skip icons use
    /// logical SF Symbol names that mirror in RTL instead of fixed .left/.right.
    func testDirectionalSymbolsUseLogicalNames() {
        XCTAssertEqual(BreadcrumbBar.separatorSymbol, "chevron.forward")
        XCTAssertEqual(SubstitutionRuleRow.replacementArrowSymbol, "arrow.forward")
        XCTAssertEqual(SkipUnit.paragraph.iconName(forward: false), "text.justify.leading")
        XCTAssertEqual(SkipUnit.paragraph.iconName(forward: true), "text.justify.trailing")
        for symbol in [
            BreadcrumbBar.separatorSymbol,
            SubstitutionRuleRow.replacementArrowSymbol,
            SkipUnit.paragraph.iconName(forward: false),
            SkipUnit.paragraph.iconName(forward: true),
        ] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "Missing SF Symbol: \(symbol)")
        }
    }
}
