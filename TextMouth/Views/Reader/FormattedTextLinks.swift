import SwiftUI
import TextMouthBase
#if os(macOS)
import AppKit
#else
import UIKit
import WebKit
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
/// Open is handed the link the alert was shown for. The Mac's alert ends the
/// question before Open's action runs, so the action holds the link itself.
/// On the iPhone the alert's own Cancel is also its preferred action, which
/// is what UIKit presses for a hardware Return.
private struct FormattedTextLinkQuestion: ViewModifier {
    /// The coordinator whose page holds the link.
    @ObservedObject var coordinator: FormattedTextCoordinator

    #if os(iOS)
    /// Only this page's question can go away with the page.
    @State private var phoneQuestion: UIAlertController?
    #endif

    /// Present the platform's question while this page is in front.
    func body(content: Content) -> some View {
        #if os(macOS)
        content.alertWithSafeKeys(
            question, isPresented: isAsking,
            cancel: BookContentWording.cancelLinkTitle, answer: BookContentWording.openLinkTitle, isDestructive: false
        ) { [link = coordinator.linkQuestion] in
            if let link { coordinator.openAskedLink(link) }
        }
        #else
        content
            .onChange(of: coordinator.linkQuestion) { _, link in
                if let link { ask(onPhoneAbout: link) }
                else { phoneQuestion = nil }
            }
            .onDisappear {
                // The page can go before the view has presented its question.
                phoneQuestion?.dismiss(animated: false)
                phoneQuestion = nil
                if coordinator.linkQuestion != nil { coordinator.endLinkQuestion() }
            }
        #endif
    }

    #if os(iOS)
    /// A SwiftUI Cancel with a default shortcut sometimes left this question
    /// up on Return. Give UIKit both roles on one action. This works over a
    /// feed's sheet as well as the reader and takes no key from another alert.
    private func ask(onPhoneAbout link: FormattedTextLinkPolicy.WebLink) {
        let page = coordinator.webView
        guard let window = page.window as? MagicTapWindow, let front = window.frontController,
              let screen = front.viewIfLoaded, page.isDescendant(of: screen), !front.isBeingDismissed else {
            // The link's page was covered or closed before the question came up.
            coordinator.endLinkQuestion()
            return
        }
        let alert = UIAlertController(title: link.question, message: nil, preferredStyle: .alert)
        let cancel = UIAlertAction(title: BookContentWording.cancelLinkTitle, style: .cancel) { [weak coordinator] _ in
            guard let coordinator, coordinator.linkQuestion == link else { return }
            #if DEBUG && targetEnvironment(simulator)
            // The keyboard test can distinguish Cancel from an Open that
            // found no browser. No link or book text goes in the note.
            if let folder = PhoneLaunchRequest.noteFolder(PhoneLaunchRequest.keysVariable, ProcessInfo.processInfo.environment) {
                PhoneLaunchRequest.note("web link Cancel", in: folder) // l10n: no (test diagnostic)
            }
            #endif
            coordinator.endLinkQuestion()
        }
        alert.addAction(cancel)
        alert.addAction(UIAlertAction(title: BookContentWording.openLinkTitle, style: .default) { [weak coordinator] _ in
            guard let coordinator, coordinator.linkQuestion == link else { return }
            coordinator.openAskedLink(link)
        })
        alert.preferredAction = cancel
        phoneQuestion = alert
        front.present(alert, animated: true)
    }
    #else
    /// What the alert asks.
    private var question: String { coordinator.linkQuestion?.question ?? "" }

    /// Whether the alert is up. Cancel, Open, Escape, or the alert going away
    /// by itself makes it false, which ends the question.
    private var isAsking: Binding<Bool> {
        Binding(
            get: { coordinator.linkQuestion != nil },
            set: { isAsking in if !isAsking { coordinator.endLinkQuestion() } }
        ).droppingRepeats
    }
    #endif
}

extension View {
    /// Shows the question a web link of `coordinator`'s page asks before it
    /// opens (`FormattedTextCoordinator.linkQuestion`).
    func formattedTextLinkQuestion(of coordinator: FormattedTextCoordinator) -> some View {
        modifier(FormattedTextLinkQuestion(coordinator: coordinator))
    }
}
