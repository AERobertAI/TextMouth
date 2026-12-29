import CoreGraphics
import TextMouthBase

/// What a Library window says of its views (the design of October 30, 2026,
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md, section 9, "The Library window"):
/// the View pop-up's bound, the sentence a view listing nothing shows, what
/// is announced when the view a window shows is deleted, the Sort menu of a
/// view listing only feeds, and Go to View's submenu and announcements. The
/// same words on screen, to VoiceOver, and on a braille display.
enum LibraryViewPickerWording {
    /// The widest the View pop-up grows, so a long view name never makes the
    /// window's content wider than the window, which once ended the test
    /// host (the design's section 6).
    static let pickerWidthLimit: CGFloat = 320

    /// The row a view shows while it lists nothing at all: the Feeds view, a
    /// view the listener made, and any view without a Books section
    /// (`LibraryView.showsEmptySentence`).
    static var emptyView: String {
        // Translators: Empty-state row in Library views without a Books section (Feeds or custom views).
        InterfaceText.line("libraryViewPicker.emptyView", "Nothing matches this view now.")
    }

    /// Announce a deleted view and the name of the one that replaced it.
    static func deletedView(nowShowing name: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        if isPhone {
            // Translators: Announced in iPhone Library when view is deleted. %@: replacement view name.
            return InterfaceText.line("libraryViewPicker.deletedViewPhone", "This view was deleted. Now showing \(name).")
        }
        // Translators: Announced by Library window when shown view is deleted. %@: fallback view name.
        return InterfaceText.line("libraryViewPicker.deletedView", "The view this window showed was deleted. It now shows \(name).")
    }

    /// The one item of the Sort menu of a view listing only feeds, which are
    /// always listed by title.
    static var feedsOrderName: String {
        // Translators: Field label (marker, recording, Edit Details) and Sort option (books and feed-only views).
        InterfaceText.line("common.title", "Title")
    }
    /// The Sort button's spoken label in a view listing only feeds.
    static var feedsSortMenuLabel: String {
        // Translators: Spoken label of Sort button in a feeds-only view.
        InterfaceText.line("libraryViewPicker.feedsSortMenuLabel", "Sort feeds by Title")
    }
    /// The hint of that one item, which says why there is no other.
    static var feedsOrderHint: String {
        // Translators: Hint of the sole Feeds order item.
        InterfaceText.line("libraryViewPicker.feedsOrderHint", "Feeds are always listed by title")
    }
    /// What VoiceOver says when that item is chosen.
    static var feedsOrderAnnouncement: String {
        // Translators: Announced when the Feeds order item is chosen.
        InterfaceText.line("libraryViewPicker.feedsOrderAnnouncement", "Feeds are listed by title")
    }

    // MARK: - Go to View (Design Section 6)

    /// The Library menu's submenu listing the views the key Library window
    /// offers, each item titled by its view's name.
    static var goToViewMenuTitle: String {
        // Translators: Library menu submenu listing views of the front Library window.
        InterfaceText.line("libraryViewPicker.goToViewMenuTitle", "Go to View")
    }
    /// The submenu's one item, dimmed, while no Library window is in front.
    static var noLibraryWindow: String {
        // Translators: Dimmed Go to View submenu item when no Library window is frontmost.
        InterfaceText.line("libraryViewPicker.noLibraryWindow", "No Library Window")
    }

    /// What a window says on going to the view `name` by Go to View's key or
    /// menu item: the name, then `counts`, what the view lists there
    /// (`CountWording.listItems(of:feeds:)`), as "All Items, 743 books, 2
    /// feeds".
    static func wentToView(name: String, counts: String) -> String {
        // Translators: Comma-joins two parts: heading + detail, label parts, view name + counts, or view type + visibility ("always"). %1$@: first part. %2$@: second part.
        InterfaceText.line("sentence.commaJoined", "\(name), \(counts)")
    }

    /// What a window says on going to a filter view `name` that lists
    /// nothing now: "New Episodes, nothing matches this view now.", in the
    /// words of the row such a view shows (`emptyView`), rather than a count
    /// of nothing (review of October 31, 2026, finding 10).
    static func wentToEmptyView(name: String) -> String {
        // Translators: Announced by Go to View for empty filter view. %@: view name. Lowercase match of emptyView row.
        InterfaceText.line("libraryViewPicker.wentToEmptyView", "\(name), nothing matches this view now.")
    }

    /// What a window says when Go to View `number` has no view, Go to View
    /// reaching `reached` views, those its keys count: "There is no view 7.
    /// Go to View reaches 6 views." A view a pop-up keeps only because its
    /// window shows it is never counted (review finding 10).
    static func noView(number: Int, reached: Int) -> String {
        let place = String(number)
        // Translators: Announced when Go to View shortcut has no view. %1$@: pressed number (no digit grouping). %2$lld: available views.
        return InterfaceText.line("libraryViewPicker.noView", "There is no view \(place). Go to View reaches \(number: reached) views.")
    }
}
