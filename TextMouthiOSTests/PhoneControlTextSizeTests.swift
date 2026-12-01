import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// `PhoneControl` follows a change of text size on a screen already showing (B41): its button takes the new size's
/// headline font, and SwiftUI measures it again, so its title grows and wraps instead of being cut by the height it had.
///
/// Apple's audit steps through the text sizes on the screen it audits. In train 1130-2113 (iOS 27.2), the recording kept
/// with the audio editor's audit showed the Step control stay 44 points tall while its title grew, cut to "Step: 1" and then
/// "Step:", and the time display cut to "0:00 of"; the audit named both titles as clipped. Each test hosts a screen built as
/// the editor's is, shows it at the default size, changes the size in place, as Larger Text or the audit does, and measures
/// the control. The Step screen reads no text size of its own, so before the fix nothing measured its control again.
///
/// Nothing here plays, types, or speaks.
@MainActor
final class PhoneControlTextSizeTests: XCTestCase {
    /// The size of the phone the audit runs on, the iPhone 17, in points.
    private static let screenSize = CGSize(width: 402, height: 874)

    /// How far a measured height may be from a frame: frames are rounded to the screen's pixels, a third of a point.
    private static let rounding: CGFloat = 0.5

    // MARK: - The Tests

    /// The audio editor's Step control, on a screen that reads no text size of its own, grows with a new size in place.
    func testAControlOnAScreenThatReadsNoTextSizeGrowsWithIt() throws {
        try assertTheControlGrowsInPlace(on: StepScreen.self)
    }

    /// The audio editor's time display, whose screen reads the text size for its scaled height, grows with it in place.
    func testAControlOnAScreenThatReadsTheTextSizeGrowsWithIt() throws {
        try assertTheControlGrowsInPlace(on: TimeScreen.self)
    }

    // MARK: - Hosting and Measuring

    /// Hosts `Screen` in a window at the default text size, then at the largest, changed in place, and checks the one
    /// `PhoneControlButton` it holds: its title is drawn in the largest size's headline font, the title's label and the
    /// button each hold all of the title's words, and the button grew.
    private func assertTheControlGrowsInPlace<Screen: HostedScreen>(
        on screen: Screen.Type, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "The test host has no window scene",
            file: file, line: line
        )
        let textSize = HostedTextSize()
        let controller = UIHostingController(rootView: TextSizeHost<Screen>(textSize: textSize))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.screenSize)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        settle(controller.view)

        let button = try XCTUnwrap(
            first(PhoneControlButton.self, in: controller.view), "No PhoneControlButton on the hosted screen", file: file, line: line
        )
        let heightBefore = button.bounds.height

        textSize.size = .accessibility5
        settle(controller.view)

        let title = try XCTUnwrap(button.configuration?.title, "The control has no title", file: file, line: line)
        let label = try XCTUnwrap(
            first(UILabel.self, in: button) { $0.text == title || $0.attributedText?.string == title },
            "No label of the control shows \"\(title)\"", file: file, line: line
        )
        let largest = UIFont.preferredFont(
            forTextStyle: .headline, compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        )
        XCTAssertEqual(
            font(of: label)?.pointSize ?? 0, largest.pointSize, accuracy: Self.rounding,
            "\"\(title)\" is not drawn in the largest text size's headline font", file: file, line: line
        )
        let labelNeeds = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(
            label.bounds.height + Self.rounding, labelNeeds,
            "\"\(title)\" is cut: its label is \(label.bounds.height) points tall for words that need \(labelNeeds)", file: file, line: line
        )
        let buttonNeeds = button.sizeThatFits(CGSize(width: button.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(
            button.bounds.height + Self.rounding, buttonNeeds,
            "The control is \(button.bounds.height) points tall for a title that needs \(buttonNeeds): it was not measured again",
            file: file, line: line
        )
        XCTAssertGreaterThan(
            button.bounds.height, heightBefore, "The control kept its height, \(heightBefore) points, at the largest text size",
            file: file, line: line
        )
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

/// The text size of a hosted screen, which a test changes in place.
@MainActor
private final class HostedTextSize: ObservableObject {
    /// The size the screen is shown at.
    @Published var size: DynamicTypeSize = .large
}

/// A screen a test hosts: made with no arguments, so it holds nothing that changes, and SwiftUI finds each new copy the same
/// as the last and does not run its body again. A new text size reaches what is inside only through the environment.
private protocol HostedScreen: View {
    init()
}

/// Shows `Screen` at the size `textSize` holds.
private struct TextSizeHost<Screen: HostedScreen>: View {
    /// The size, which a test changes in place.
    @ObservedObject var textSize: HostedTextSize

    var body: some View {
        Screen().dynamicTypeSize(textSize.size)
    }
}

/// The audio editor's Step control as its screen holds it (`PhoneAudioEditorView`'s `stepControl`): in a scroll view, in a
/// view that reads no text size of its own.
private struct StepScreen: HostedScreen {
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
private struct TimeScreen: HostedScreen {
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
