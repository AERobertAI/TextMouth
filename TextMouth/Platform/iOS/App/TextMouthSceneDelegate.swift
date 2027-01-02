import SwiftUI
import UIKit
import UserNotifications

/// The iPhone app's one scene: it makes the window, and passes the system's
/// calls on to the model's life cycle (`PhoneLifeCycle`), which every slice
/// joins, so that no slice edits this file. These are UIKit's documented calls,
/// which is why SwiftUI's `scenePhase` and `onOpenURL` are not used.
final class TextMouthSceneDelegate: UIResponder, UIWindowSceneDelegate {
    /// The scene's window. UIKit's protocol asks the delegate to hold it.
    var window: UIWindow?

    /// Makes the window over the app's one model, shows it, and opens any file
    /// the scene was made for: at a cold launch a file arrives in the connection
    /// options, which the header calls the contexts "to handle on connection".
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        // The model was made as launching finished, its library's index read
        // on the main thread: about 134 milliseconds for 643 books on the
        // development Mac. Nothing it does needs the scene or the window.
        let model = TextMouthAppDelegate.model
        let window = MagicTapWindow(windowScene: windowScene)
        window.session = model.session
        // UIKit's bars and VoiceOver's language follow the interface language (FR39).
        window.followInterfaceLanguage()
        window.forgetKeysWithTheKeyboard()
        window.rootViewController = UIHostingController(rootView: PhoneRootView(model: model).followsInterfaceLanguage())
        self.window = window
        window.makeKeyAndVisible()
        var opened = connectionOptions.urlContexts.map(\.url)
        #if DEBUG
        // A UI test, or a run in the simulator, sends a book by its path, as
        // another app would at a cold launch (PhoneLaunchRequest).
        opened += PhoneLaunchRequest.filesToOpen(ProcessInfo.processInfo.environment)
        #endif
        // A cold launch can deliver the tap here before the first activation.
        if let response = connectionOptions.notificationResponse, response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let request = response.notification.request
            if let target = PhoneFeedAnnouncements.Destination(info: request.content.userInfo) {
                PhoneFeedsHub.shared.open(target, requestID: request.identifier, in: model)
            }
        }
        take(opened)
    }

    /// Opens what another app sends while the scene is connected.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        take(URLContexts.map(\.url))
    }

    /// Takes what another app sent, at launch or later: files go to the
    /// import, and a link of TextMouth's own (FR73, `AddLink`) is no file.
    /// The first link opens Add from URL with its web address filled in, and
    /// any after it are dropped, since one sheet takes one address.
    private func take(_ urls: [URL]) {
        let model = TextMouthAppDelegate.model
        let (links, files) = AddLink.sorted(urls)
        model.lifeCycle.sceneOpened(files)
        guard let link = links.first else { return }
        let isActive = window?.windowScene?.activationState == .foregroundActive
        PhoneAddFromURLHub.shared.take(link: link, in: model.library, isActive: isActive)
    }

    /// The scene went to the background: what is registered runs inside a
    /// background task, begun at once, since Apple's documentation says to
    /// begin one "as early as possible", not at the end of this method.
    func sceneDidEnterBackground(_ scene: UIScene) {
        let endTask = TextMouthAppDelegate.beginBackgroundTask(named: "Saving the book's place") // l10n: no (a background task's name, in the system's diagnostics only)
        TextMouthAppDelegate.model.lifeCycle.sceneDidEnterBackground()
        endTask()
    }

    /// The scene is coming back toward the foreground.
    func sceneWillEnterForeground(_ scene: UIScene) {
        TextMouthAppDelegate.model.lifeCycle.sceneWillEnterForeground()
    }

    /// Key releases can go to the interrupting app. Let an in-flight
    /// announcement finish, holding retries for return.
    func sceneWillResignActive(_ scene: UIScene) {
        (window as? MagicTapWindow)?.resetHardwareKeys()
        VoiceOverAnnouncer.results.sceneResigned()
    }

    /// The scene became active.
    func sceneDidBecomeActive(_ scene: UIScene) {
        #if DEBUG
        // For a UI test that looks at settled screens (PhoneLaunchRequest). Here, not as the scene connects, so that
        // nothing UIKit does with this switch as it launches comes after it.
        if PhoneLaunchRequest.keepsTheScreenStill(ProcessInfo.processInfo.environment) { UIView.setAnimationsEnabled(false) }
        #endif
        VoiceOverAnnouncer.results.sceneBecameActive()
        TextMouthAppDelegate.model.lifeCycle.sceneDidBecomeActive()
        // A link that launched TextMouth, or brought it back, fills in its sheet now (FR73).
        PhoneAddFromURLHub.shared.offerWaitingLink(in: TextMouthAppDelegate.model.library)
    }
}
