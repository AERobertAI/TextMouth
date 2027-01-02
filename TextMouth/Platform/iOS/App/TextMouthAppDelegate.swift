import TextMouthBase
import TextMouthSearch
import UIKit

/// A focused field or list can consume Escape before the window sees the
/// press. The app sees the original event, including modifier releases.
final class PhoneApplication: UIApplication {
    /// Give UIKit first use of every event. A sheet gets a second chance
    /// only for a down that neither the recorder nor the window took.
    override func sendEvent(_ event: UIEvent) {
        guard let presses = event as? UIPressesEvent else {
            super.sendEvent(event)
            return
        }
        let window = MagicTapWindow.current
        let fallback = window?.beforeKeyDispatch(presses)
        #if DEBUG && targetEnvironment(simulator)
        let note = MagicTapWindow.noteKey(presses, to: window)
        defer { note?() }
        #endif
        super.sendEvent(event)
        fallback?()
    }
}

/// TextMouth's iPhone app begins here, on UIKit's life cycle rather than
/// SwiftUI's `App`: its one window is a subclass, `MagicTapWindow`, which is the
/// reliable home for the magic tap, and placing a window subclass under a
/// SwiftUI `App` takes an empty scene and a delegate that may not be called.
///
/// UIKit's order at launch, from Apple's "About the app launch sequence":
/// `UIApplicationMain` makes `PhoneApplication` and this delegate; then
/// `application(_:didFinishLaunchingWithOptions:)`, where the model is made and
/// the audio session installed; then, "after the app launch completes", the
/// scene's configuration, which names the scene delegate, and that delegate's
/// `scene(_:willConnectTo:options:)`. So a launch in the background for a Play
/// from the lock screen, which may connect no scene, still has the model and the
/// media commands' targets. Nothing has run on iOS yet, so this order is the
/// documentation's, not an observation.
@main
final class TextMouthAppDelegate: UIResponder, UIApplicationDelegate {
    /// Use our UIApplication subclass with the same delegate and scene.
    static func main() {
        _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv,
                              NSStringFromClass(PhoneApplication.self), NSStringFromClass(TextMouthAppDelegate.self))
    }

    /// Removing the key from UIKit's Preferences item still opened Apple's
    /// Settings, even over Shortcuts. With our own priority command the
    /// Library heard the key and a sheet kept it out (FR123, iOS 27.2).
    ///
    /// Command-Period stands here too, since UIKit finds the menu's commands
    /// whatever has the keyboard. The same command among the window's
    /// `keyCommands` stopped a search while its field was being typed in, but
    /// with no field in use iOS brought the key and UIKit ran nothing, in 15
    /// of 15 tries on iOS 27.2 (B332).
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system === UIMenuSystem.main else { return }
        let menu = UIMenu(title: "", identifier: .preferences, options: .displayInline, children: MagicTapWindow.menuCommands)
        if builder.menu(for: .preferences) != nil {
            builder.replace(menu: .preferences, with: menu)
        } else {
            let parent: UIMenu.Identifier = builder.menu(for: .application) == nil ? .root : .application
            builder.insertChild(menu, atStartOfMenu: parent)
        }
    }

    /// The app's one model, made at its first use and kept for the process.
    /// It belongs to the process, not to a scene delegate: Apple's documentation
    /// says UIKit "may also disconnect a scene in order to reclaim memory", and
    /// a scene that comes back has a new delegate, while the book may have
    /// played on all that time.
    static let model = PhoneAppModel()

    /// Makes the model, before any scene connects, gives its life cycle a hold
    /// that is a background task, and installs the audio session over its
    /// session: the category, the observers, and the remote commands' targets,
    /// which must be in place for a Play to wake a killed app (the engineer's
    /// review, F9; `PhoneAudioSession.install(session:)`). Not in this
    /// delegate's initializer, which runs inside `UIApplicationMain` before
    /// launching has begun.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The lower modules' seams (FR76), the diagnostic log's files first, before anything logs.
        LaunchSeams.install()
        // The interface-text engine's problems (a missing or damaged pack, an unknown ID) go to the debug log.
        InterfaceText.reportProblemsToDiagnosticLog()
        // Sync (FR43), before the model is first made, since the library's launch checks read the cloud services: a book
        // only in the sync folder is answered as a cloud book, and the folder is reached as the phone reaches files.
        // Both do nothing until a sync folder is chosen (R1).
        CloudServices.bookStorage = StoreBookStorage(wrapping: CloudServices.bookStorage)
        SyncFolderAccessFactory.make = { PhoneSyncFolderAccess(bookmark: $0) }
        // A folder picked in Files is bookmarked, and a stale bookmark renewed, with its security scope open.
        SyncFolderAccessFactory.makeBookmark = { try? PhoneSyncFolderAccess.makeBookmark(of: $0) }
        SyncFolderAccessFactory.renewedBookmark = { bookmark in
            // A bookmark that finds nothing (or only a deleted folder) renews to nothing: the center keeps the old one and
            // its status says the folder is missing.
            (try? PhoneSyncFolderAccess.renewedBookmark(for: bookmark)) ?? nil
        }
        // Search Library's file access, as on the Mac, before the model is first made: it reaches books' files as
        // maintenance does, never downloading one (FR02).
        LibrarySearchFiles.install(MaintenanceFileAccess.live)
        #if DEBUG
        // A UI test of the index recovery (B98) has the library start with an index that can't be read.
        PhoneLaunchRequest.damageIndex(at: TextMouthPaths.libraryIndexFile, ProcessInfo.processInfo.environment)
        #endif
        let model = Self.model
        model.lifeCycle.beginHold = { name in
            Self.beginBackgroundTask(named: name)
        }
        PhoneAudioSession.install(session: model.session)
        joinTheSlices(on: model)
        // A spoken audio export's kept chapters outlive the app by a week, as on the Mac: an export iOS ended, or the
        // person closed, goes on from them. Older ones, and any other leftover, are removed now, off the main thread,
        // unless an export has already begun.
        SpeechExportStore.sweepInBackground()
        // Reclaim large temporary files left by a terminated share sheet.
        DispatchQueue.global(qos: .utility).async { KeptCopyShares.current.removeEarlierShares() }
        return true
    }

    /// Joins the work of the slices that meet only here, once, at launch,
    /// before any scene connects, so that a launch in the background (for a
    /// remote Play, with no scene) has them too:
    /// - the life cycle's background work (Slice 6), with the audio session's
    ///   deactivation (Slice 5) and the memory guard's check on look-ahead
    ///   renders, which the two slices left to be joined where both are seen;
    /// - the import copier (Slice 3), which takes the files other apps hand
    ///   over, so a file sent at a cold launch is copied under its scope
    ///   rather than imported directly;
    /// - what keeps the screen on while the library works, over the holds the
    ///   model gave the library;
    /// - the short sounds (B49), whose previews ask the audio session, which
    ///   hears each return to the screen on their account;
    /// - Speak Info's speaker (FR86), with whether VoiceOver runs, which
    ///   decides how a summary is said, the audio session's answer, and what
    ///   pauses a playing book while the app's voice speaks;
    /// - the sync's moments (FR43): each activation, and the move to the background;
    /// - the feeds' refresh in the background (FR53, phase F2): the system's
    ///   task is registered here, before launch ends, as Apple requires, and
    ///   asked for now and at each move to the background;
    /// - the reader's model (Slice 4), so the AirPods' and the lock screen's
    ///   skips take the phone's one move path before the reader's screen has
    ///   ever been shown;
    /// - the audio editor's hub (FR53), with the session's readers, the audio
    ///   session, and the life cycle's holds;
    /// - transcription's hub (DR27), with the system's continued task and the
    ///   life cycle's holds and moments;
    /// - the actions in Shortcuts and Siri (FR128), with the session's reader.
    private func joinTheSlices(on model: PhoneAppModel) {
        PhoneBackgroundWork.deactivateAudioIfIdle = {
            // A summary the app's voice is speaking stops first: the session
            // must not go from under a synthesizer still speaking.
            PhoneSpeakInfo.shared.stopSpeaking()
            PhoneAudioSession.shared.deactivateIfIdle()
        }
        SpeechRenderCoordinator.shared.mayRenderAhead = {
            PlaybackMemoryGuard.mayRenderAhead()
        }
        PhoneBackgroundWork.install(on: model)
        LibraryWorkPower.shared.attach(to: model.library)
        model.soundEffects.previewMayStart = { PhoneAudioSession.shared.previewMayStart() }
        model.lifeCycle.onWillEnterForeground { PhoneAudioSession.shared.returnsToTheScreen() }
        PhoneSpeakInfo.shared.voiceOverRuns = { UIAccessibility.isVoiceOverRunning }
        PhoneSpeakInfo.shared.audioMayStart = { PhoneAudioSession.shared.audioMayStart() }
        PhoneSpeakInfo.shared.audioEnded = { PhoneAudioSession.shared.deactivateIfIdle() }
        PhoneSpeakInfo.shared.pauseBook = { [session = model.session] in session.pauseBookForPreview() }
        PhoneImportCopier.shared.install()
        // A launch with no screen (a remote Play) has no foreground yet: its first opening is a moment of its own.
        PhoneSyncLifeCycle.install(on: model.lifeCycle, launchedInBackground: UIApplication.shared.applicationState == .background)
        PhoneFeedsHub.shared.install(on: model)
        PhoneFeedBackgroundRefresh.install(on: model)
        _ = PhoneReaderModel.attached(to: model.session)
        PhoneAudioEditorWiring.install(on: model)
        PhoneFileEditorWiring.install(on: model)
        PhoneTranscriptionWiring.install(on: model)
        AppActions.install(AppActions.App(
            readerInReach: { [session = model.session] in session.readerInReach },
            library: { [library = model.library] in library },
            playFromAnywhere: { [session = model.session] in session.playFromAnywhere() },
            aPlayWaits: { [session = model.session] in session.aPlayWaits },
            playsOnByItself: { [session = model.session] in session.playsOnByItself($0) },
            collectingPlayRefusals: { try await PhoneAudioSession.shared.collectingRefusals(during: $0) },
            pause: { [session = model.session] in session.pauseFromAnywhere() },
            importCopies: { PhoneImportCopier.shared.addForAnAction($0) }
        ))
    }

    /// Names `TextMouthSceneDelegate` for every scene, in code. The iOS
    /// Info.plist (TextMouth/Platform/iOS/Info.plist, which
    /// Scripts/ios/sync-info-plist.py writes) declares one scene at a time and
    /// no configurations, and with none in the
    /// Info.plist, the header says, the configuration comes back with no scene
    /// class, delegate class, or storyboard. So both classes are set here, the
    /// scene's too, since the documentation does not say what a nil scene class
    /// does, and says "typically, you specify the UIWindowScene class".
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.sceneClass = UIWindowScene.self
        configuration.delegateClass = TextMouthSceneDelegate.self
        return configuration
    }

    /// The system woke the app, or launched it, to deliver what the feed
    /// downloads' background session did meanwhile (FR53, phase F3). The
    /// handler is kept, and called on the main queue once the session's
    /// delegate has heard that every event was delivered and each file that
    /// arrived is in its item's package (`FeedBackgroundEvents`). The session
    /// itself is made as the feed engine starts, in this same launch, and the
    /// events follow it. A session that is not the feed downloads' is
    /// nobody's: its handler is called at once.
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == FeedBackgroundSession.identifier, let transfers = FeedBackgroundTransfers.app else {
            completionHandler()
            return
        }
        transfers.events.hold(completionHandler)
    }

    /// A second home for the magic tap, after the window: the application's
    /// delegate is the last responder VoiceOver asks. As at the window, the
    /// audio editor takes the tap while it shows.
    override func accessibilityPerformMagicTap() -> Bool {
        if PhoneAudioEditorHub.shared.performMagicTap() { return true }
        return Self.model.session.performMagicTap()
    }

    /// Begins a background task named `name`, and returns what ends it, once,
    /// however often it is called. Apple's documentation: each task "must be
    /// ended", or "the system kills the app", and the expiration handler runs
    /// "shortly before the app's remaining background time reaches 0", so it
    /// ends the task too.
    static func beginBackgroundTask(named name: String) -> @MainActor () -> Void {
        let task = BackgroundTask()
        task.identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            task.end()
        }
        return { task.end() }
    }
}

/// One background task, ended once.
@MainActor
private final class BackgroundTask {
    /// The task, or `.invalid` once ended or never granted.
    var identifier = UIBackgroundTaskIdentifier.invalid

    /// Ends the task, if it is still running.
    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
