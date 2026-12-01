import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// `PhoneControl` follows each change of text size on a screen already showing (B41): its title takes the new size's
/// headline font and is laid out again, and SwiftUI measures the control again, so the title grows and wraps instead of
/// being cut by the frame it had.
///
/// Apple's audit steps through the text sizes, smallest to largest, on the screen it audits. In train 1130-2113 (iOS 27.2),
/// the recording kept with the audio editor's audit showed its Step control stay 44 points tall while its title grew, cut to
/// "Step:"; once the control was measured again (train 1130-2350), the recording still showed both titles keep the old font's
/// width at the sizes where the control keeps its 44 points, their larger words wrapped and cut ("Step: 1", "0:00 of"). The
/// audit named both titles as clipped each time. Each test hosts a screen built as the editor's is and steps its window's
/// text size through every size in place, as Larger Text or the audit does, measuring the control at each.
///
/// Nothing here plays, types, or speaks.
@MainActor
final class PhoneControlTextSizeTests: XCTestCase {
    /// The size of the phone the audit runs on, the iPhone 17, in points.
    private static let screenSize = CGSize(width: 402, height: 874)

    /// How far a measured height may be from a frame: frames are rounded to the screen's pixels, a third of a point.
    private static let rounding: CGFloat = 0.5

    /// The text sizes in the order the audit's recording shows it stepping through them: every size, smallest first.
    private static let steps: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ]

    // MARK: - The Tests

    /// The audio editor's Step control, on a screen that reads no text size of its own, follows every size in place.
    func testAControlOnAScreenThatReadsNoTextSizeFollowsEverySize() throws {
        try assertTheControlFollowsEverySize(on: StepScreen())
    }

    /// The audio editor's time display, whose screen reads the text size for its scaled height, follows every size in place.
    func testAControlOnAScreenThatReadsTheTextSizeFollowsEverySize() throws {
        try assertTheControlFollowsEverySize(on: TimeScreen())
    }

    // MARK: - Hosting and Measuring

    /// Hosts `screen` in a window at the default text size, then steps the window's text size through `steps` in place,
    /// and checks the one `PhoneControlButton` it holds at each size: its title is drawn in that size's headline font, and
    /// the title's label and the button each hold all of the title's words. Every size's shortfalls are listed together.
    /// At the largest size the button must also be taller than at the default size.
    private func assertTheControlFollowsEverySize(on screen: some View, file: StaticString = #filePath, line: UInt = #line) throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "The test host has no window scene",
            file: file, line: line
        )
        let controller = UIHostingController(rootView: screen)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.screenSize)
        window.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        settle(controller.view)

        let button = try XCTUnwrap(
            first(PhoneControlButton.self, in: controller.view), "No PhoneControlButton on the hosted screen", file: file, line: line
        )
        let defaultHeight = button.bounds.height
        var shortfalls: [String] = []
        for size in Self.steps {
            window.traitOverrides.preferredContentSizeCategory = size
            settle(controller.view)
            shortfalls += measure(button, at: size)
        }
        XCTAssertTrue(shortfalls.isEmpty, "The control did not follow the text size: " + shortfalls.joined(separator: "; "), file: file, line: line)
        XCTAssertGreaterThan(
            button.bounds.height, defaultHeight,
            "The control kept its default height, \(defaultHeight) points, at the largest text size", file: file, line: line
        )
    }

    /// What `button` falls short of at the text size `size`: its title not drawn in that size's headline font, its label
    /// shorter than the title's words need at the label's width, or the button shorter than its title needs at its width.
    /// Empty when it holds them all.
    private func measure(_ button: PhoneControlButton, at size: UIContentSizeCategory) -> [String] {
        guard let title = button.configuration?.title else { return ["\(size.rawValue): the control has no title"] }
        guard let label = first(UILabel.self, in: button, where: { $0.text == title || $0.attributedText?.string == title }) else {
            return ["\(size.rawValue): no label shows \"\(title)\""]
        }
        var shortfalls: [String] = []
        let wanted = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
        let drawn = font(of: label)?.pointSize ?? 0
        if abs(drawn - wanted.pointSize) > Self.rounding {
            shortfalls.append("\(size.rawValue): \"\(title)\" in \(drawn) points, not \(wanted.pointSize)")
        }
        let labelNeeds = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
        if label.bounds.height + Self.rounding < labelNeeds {
            shortfalls.append("\(size.rawValue): \"\(title)\" is cut, its label \(label.bounds.size) for words needing \(labelNeeds) points")
        }
        let buttonNeeds = button.sizeThatFits(CGSize(width: button.bounds.width, height: .greatestFiniteMagnitude)).height
        if button.bounds.height + Self.rounding < buttonNeeds {
            shortfalls.append("\(size.rawValue): the control is \(button.bounds.height) points tall for a title needing \(buttonNeeds)")
        }
        return shortfalls
    }

    /// Lays `view` out and lets SwiftUI and UIKit finish what a change set off: three passes, each with a tenth of a second
    /// of the run loop.
    private func settle(_ view: UIView) {
        for _ in 0..<3 {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }

    /// The first view of type `T` that `matches`, in `view`'s tree: `view` itself, then its subviews, depth first.
    private func first<T: UIView>(_ type: T.Type, in view: UIView, where matches: (T) -> Bool = { _ in true }) -> T? {
        if let found = view as? T, matches(found) { return found }
        for subview in view.subviews {
            if let found = first(type, in: subview, where: matches) { return found }
        }
        return nil
    }

    /// The font `label` draws its words in: its attributed text's, as a button's configuration sets it, else its own.
    private func font(of label: UILabel) -> UIFont? {
        if let text = label.attributedText, text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
            return font
        }
        return label.font
    }
}

// MARK: - The Hosted Screens

/// The audio editor's Step control as its screen holds it (`PhoneAudioEditorView`'s `stepControl`): in a scroll view, in a
/// view that reads no text size of its own.
private struct StepScreen: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PhoneControl(describe: { PhoneAudioEditorControls.step(.skip) }, showsValue: true)
            }
            .padding(.horizontal, 16)
        }
    }
}

/// The audio editor's time display as its screen holds it (`PhoneAudioEditorTimeDisplay`): at least a scaled height, so this
/// view reads the text size, and SwiftUI runs its body again when the size changes. Its words are the editor's at the start
/// of a six-second recording.
private struct TimeScreen: View {
    /// The display's least height, as the editor's: 88 points, scaled as the title 2 style is.
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 88

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PhoneControl(describe: {
                    PhoneControlDescription(
                        label: AudioEditorWording.positionLabel, value: "0 seconds of 6 seconds",
                        traits: [.button, .adjustable, .startsMediaSession], visibleTitle: "0:00 of 0:06"
                    )
                })
                .frame(minHeight: height)
            }
            .padding(.horizontal, 16)
        }
    }
}
