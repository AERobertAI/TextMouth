import SwiftUI
import UIKit
import XCTest

/// A sheet of the iPhone app in a window of its own, and the list UIKit draws there.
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

    /// The view UIKit draws a list with, the first one in `view`'s tree.
    func collection(in view: UIView) -> UICollectionView? {
        view as? UICollectionView ?? view.subviews.lazy.compactMap { self.collection(in: $0) }.first
    }
}
