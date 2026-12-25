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

/// The buttons of what a reader asks as it opens a scan (`ScanQuestion`), the
/// same in both apps. The first is the Mac's default, and Escape presses the last.
struct ScanQuestionButtons: View {
    let question: ScanQuestion
    /// The reader that asks, which does what the button says.
    let reader: ReaderViewModel?

    var body: some View {
        switch question {
        case .readAgain:
            Button(ScanReadingWording.readAgainButton) { reader?.readScanAgain() }
            Button(ScanReadingWording.leaveButton, role: .cancel) { reader?.leaveScan() }
        case .lessText(let pages):
            PoorerPagesAlert.buttons { reader?.settle(pages, with: $0) }
        }
    }
}
