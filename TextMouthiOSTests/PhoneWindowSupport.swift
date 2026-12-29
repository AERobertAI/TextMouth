import SwiftUI
import TextMouthBase
import UIKit
import XCTest
@testable import TextMouth

/// A sheet of the iPhone app in a window of its own, the list UIKit draws there, and a window that takes the keyboard's keys.
@MainActor
extension XCTestCase {
    /// A window as wide as the iPhone the tests run on and `height` points high (that iPhone's height unless given), which
    /// shows `sheet` at the text size `size`. The caller hides it.
    func phoneWindow(showing sheet: some View, at size: DynamicTypeSize = .large, height: CGFloat = 874) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(size)
        window.rootViewController = UIHostingController(rootView: sheet)
        window.isHidden = false
        return window
    }

    /// Lays `view` out and lets SwiftUI and UIKit finish what a change set off: `passes` layouts, each with `seconds` of the
    /// main run loop after it.
    ///
    /// The passes end sooner once `isDone` holds at two looks in a row, with a turn of the run loop between them, in which
    /// SwiftUI would apply a change still waiting. What is wrong stays wrong for all the passes, and the caller's own
    /// checks then say so. A caller for whom nothing more may come (no field, or no more than these) gives no `isDone`:
    /// that has no event, only the whole time.
    func settle(_ view: UIView, passes: Int, of seconds: TimeInterval, until isDone: () -> Bool = { false }) {
        var looksInARow = 0
        for _ in 0..<passes {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let isSettled = runMainLoop(for: seconds) {
                looksInARow = isDone() ? looksInARow + 1 : 0
                return looksInARow == 2
            }
            if isSettled { return }
        }
    }

    /// Every view under `root`, `root` too, that `matches`, walked with a stack of its own.
    func views(in root: UIView, where matches: (UIView) -> Bool) -> [UIView] {
        var found: [UIView] = []
        var pending: [UIView] = [root]
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            if matches(view) { found.append(view) }
        }
        return found
    }

    /// The app's own kind of window with `screen` in it, which has the keyboard until the test ends.
    func keyWindow(showing screen: UIViewController) throws -> MagicTapWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let former = scene.keyWindow
        let window = MagicTapWindow(windowScene: scene)
        window.rootViewController = screen
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            screen.dismiss(animated: false)
            window.isHidden = true
            former?.makeKey()
        }
        return window
    }

    /// The view UIKit draws a list with, the first one in `view`'s tree.
    func collection(in view: UIView) -> UICollectionView? {
        view as? UICollectionView ?? view.subviews.firstResult { self.collection(in: $0) }
    }
}
