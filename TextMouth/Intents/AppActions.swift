import Foundation
import TextMouthBase

/// What TextMouth's actions in Shortcuts and Siri (FR128) ask of the running
/// app. The actions are one set of files for the Mac and the iPhone; where
/// the two differ, each app gives its answer here as it launches, before the
/// system runs the action it may have launched the app for.
@MainActor
enum AppActions {
    /// The open reader that a command reaches when no window or screen of
    /// TextMouth's gives it: the one heard, or else the one in front. Nil
    /// with no book open.
    private static var readerInReach: () -> ReaderViewModel? = { nil }

    /// Takes the app's answers, and hands the system the phrases for Siri.
    ///
    /// The app must refer to its actions somewhere. The system finds an
    /// action's type by its name, but the build that ships drops every type
    /// that nothing in the program uses: Shortcuts would still list the
    /// actions, and each would fail. Naming the phrases' provider here keeps
    /// it, and with it every action it offers.
    static func install(readerInReach: @escaping () -> ReaderViewModel?) {
        Self.readerInReach = readerInReach
        // A test's app has nothing to tell this device's Siri.
        guard !TextMouthRuntime.current.isHostedTest else { return }
        TextMouthShortcuts.updateAppShortcutParameters()
    }

    /// What Where Am I? says of the reader in reach. The name of a heading is
    /// text of the book, so a book with a password gives only its number: an
    /// answer can be kept or sent anywhere by the shortcut that asked.
    static func whereAmI() -> String {
        guard let reader = readerInReach(), reader.content != nil else { return ReaderViewModel.noBookIsLoaded }
        return reader.buildBriefWhereAmI(namingTheHeading: !reader.book.privateForLogs)
    }
}
