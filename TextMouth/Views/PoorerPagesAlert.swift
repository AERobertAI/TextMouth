import SwiftUI

/// The buttons of the question about pages that came back with less text (B225),
/// the same wherever either app asks it. The first is the Mac's default: it
/// takes no words away. Escape presses the last, which changes nothing.
@MainActor
enum PoorerPagesAlert {
    /// - Parameter choose: Given the text of the button pressed, nil for Change Nothing.
    @ViewBuilder static func buttons(choose: @escaping @MainActor (HeldTextReading.Text?) -> Void) -> some View {
        Button(ScanReadingWording.lessTextButton(.betterPages)) { choose(.betterPages) }
        Button(ScanReadingWording.lessTextButton(.whole)) { choose(.whole) }
        Button(ScanReadingWording.lessTextButton(nil), role: .cancel) { choose(nil) }
    }
}
