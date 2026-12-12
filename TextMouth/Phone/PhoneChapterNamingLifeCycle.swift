import Foundation

// PhoneChapterNamingLifeCycle.swift: the iPhone's life cycle moves the screen
// that the naming of a talking book's chapters at import watches (FMT63, D4):
// leaving the screen stops each naming under way, and the book keeps its own
// chapter names. A plain type in the phone's folder, as PhoneSyncLifeCycle is,
// so the Mac's test host runs it with a life cycle of its own, while the
// shared naming (`ChapterNamingStop`) names none of the iPhone's types.

/// Joins the naming's screen to the phone's life cycle, as each other slice joins it.
@MainActor
enum PhoneChapterNamingLifeCycle {
    /// Registers the handlers on `lifeCycle`, once for the process: the app's
    /// move to the background stops the namings under way
    /// (`ChapterNamingStop.appLeftTheScreen()`), and its return toward the
    /// foreground lets the next one run. The inactive moments in between
    /// (Control Center, a call's banner) leave the app on the screen, and the
    /// naming runs on through them.
    /// - Parameters:
    ///   - lifeCycle: The phone's life cycle.
    ///   - launchedInBackground: Whether the app was launched with no screen
    ///     yet (a remote Play, say): it starts off the screen, until its first
    ///     return toward the foreground.
    static func install(on lifeCycle: PhoneLifeCycle, launchedInBackground: Bool) {
        if launchedInBackground { ChapterNamingStop.appLeftTheScreen() }
        lifeCycle.onDidEnterBackground { ChapterNamingStop.appLeftTheScreen() }
        lifeCycle.onWillEnterForeground { ChapterNamingStop.appCameBackToTheScreen() }
    }
}
