import SwiftUI
import UIKit

/// Scrolls a panel that has a text field, on the iPhone, where SwiftUI's own
/// `ScrollView` can freeze the app for good (B145).
///
/// As the keyboard comes up, UIKit asks each view around the field for its
/// next responder while it holds Core Animation's lock. A `ScrollView`
/// answers only once it has SwiftUI's lock. The thread that draws SwiftUI's
/// animations may hold that one and be waiting for Core Animation's, and then
/// neither goes on (Apple's FB22832280, from iOS 26.2 on). A `List` answers at
/// once, so this is a list of one row, which looks and reads as a plain
/// scroll view does.
///
/// A form or a list needs none of this. `make lint-tests` refuses a text field
/// in a `ScrollView` in the iPhone's code (Scripts/test/scroll_fields.py), and
/// KeyboardChainTests holds the containers it lets pass to answering at once.
struct PhoneFieldScrollView<Content: View>: View {
    /// The panel, one view and so one row: all of it exists even where it is
    /// scrolled off the screen, its buttons' keyboard shortcuts too.
    @ViewBuilder let content: Content
    /// A view in this row identifies the panel's own list, even over another sheet.
    @State private var row = PhoneButtonPlace()

    var body: some View {
        List {
            content
                // In a list, a tap on a row presses every button in it that
                // has no style of its own.
                .buttonStyle(.borderless)
                .background(PhoneButtonPlaceReader(place: row))
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.elementFocusedNotification)) { notice in
            revealControl(in: notice)
        }
    }

    /// UIKit sees one tall row. Scroll just the control VoiceOver has
    /// already reached, leaving both VoiceOver and keyboard focus alone.
    private func revealControl(in notice: Notification) {
        guard let element = notice.userInfo?[UIAccessibility.focusedElementUserInfoKey] as? NSObject,
              let view = VoiceOverLanding.containingView(of: element),
              let anchor = row.view, let screen = anchor.window?.windowScene?.screen,
              let list = sequence(first: anchor, next: { $0.superview }).first(where: { $0 is UIScrollView }) as? UIScrollView,
              view.isDescendant(of: list) else { return }
        let frame = list.convert(element.accessibilityFrame, from: screen.coordinateSpace)
        guard !frame.isEmpty, !frame.isInfinite else { return }
        list.scrollRectToVisible(frame, animated: false)
    }
}
