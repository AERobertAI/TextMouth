import SwiftUI
import TextMouthBase
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Opening a Web Link (FR78's phase 4)

/// Opens an address outside TextMouth: a web address in the person's
/// browser, a mail address in their mail app. It is the one place the
/// formatted text leaves the app by, and `FormattedTextCoordinator.Links`
/// is the seam before it: a test hands the coordinator a recorder instead.
@MainActor
enum WebLinkOpener {
    /// Opens `url` in the app the system has for it.
    ///
    /// In a process that runs a test bundle it opens nothing, and says so
    /// in the log: a test that forgot its recorder must never put a browser
    /// or a mail app on the screen of whoever runs it.
    static func open(_ url: URL) {
        guard !TextMouthRuntime.current.hostsTestBundle else {
            // Never the address, which may name what a person reads.
            DiagnosticLog.event(.app, "FORMATTED_LINK_NOT_OPENED: a test's process opens no link")
            return
        }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

// MARK: - The Question

/// Shows the question a pressed web link asks, as an alert VoiceOver reads:
/// "Open example.com in your browser?", with Cancel and Open.
///
/// Cancel is the default button, first and pressed by Return, and Escape
/// cancels too: the link was reached by reading, and a stray Return must
/// not leave the book for the browser. Open is never pressed by a key of
/// its own.
///
/// Open is handed the link the alert was shown for (`presenting`), as Feed
/// Info's confirmation is: SwiftUI sets `isPresented` to false as a button
/// is pressed, which ends the question, and says nothing of whether that
/// comes before or after the button's action.
private struct FormattedTextLinkQuestion: ViewModifier {
    /// The coordinator whose page holds the link.
    @ObservedObject var coordinator: FormattedTextCoordinator

    func body(content: Content) -> some View {
        content.alert(
            coordinator.linkQuestion?.question ?? "",
            isPresented: Binding(
                get: { coordinator.linkQuestion != nil },
                // Cancel, Open, Escape, or the alert going away by itself.
                set: { isAsking in if !isAsking { coordinator.endLinkQuestion() } }
            ),
            presenting: coordinator.linkQuestion
        ) { link in
            Button(BookContentWording.cancelLinkTitle, role: .cancel) { coordinator.endLinkQuestion() }
                .keyboardShortcut(.defaultAction)
            Button(BookContentWording.openLinkTitle) { coordinator.openAskedLink(link) }
        }
    }
}

extension View {
    /// Shows the question a web link of `coordinator`'s page asks before it
    /// opens (`FormattedTextCoordinator.linkQuestion`).
    func formattedTextLinkQuestion(of coordinator: FormattedTextCoordinator) -> some View {
        modifier(FormattedTextLinkQuestion(coordinator: coordinator))
    }
}
