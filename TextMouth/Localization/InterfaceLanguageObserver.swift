import Combine
import Foundation
import TextMouthBase

/// Publishes a switch of language to what observes an `ObservableObject`: the menu bar's `Commands`, as they observe the
/// front window's kind. It also posts `InterfaceLanguage.didChange`. An `ObservableObject` is the interface's, so it
/// stays in the app, above TextMouthBase, where the rest of `InterfaceLanguage` is (FR76); each app installs it at launch
/// (`InterfaceLanguage.installObserver()`).
@MainActor
final class InterfaceLanguageObserver: ObservableObject {
    /// Tells the observers that the language changed.
    func publish() {
        objectWillChange.send()
        NotificationCenter.default.post(name: InterfaceLanguage.didChange, object: nil)
    }
}

extension InterfaceLanguage {
    /// Publishes a switch to the `Commands` structs, which observe it as they observe the front window's kind.
    @MainActor static let observer = InterfaceLanguageObserver()

    /// Has every switch of language, and every refresh, tell `observer` (`publishHook`). Both apps call it once at
    /// launch (`LaunchSeams.install()`).
    @MainActor static func installObserver() {
        publishHook = { observer.publish() }
    }
}
