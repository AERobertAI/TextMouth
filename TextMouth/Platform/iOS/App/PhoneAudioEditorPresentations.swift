import AVFoundation
import SwiftUI

/// What the audio editor presents over every iPhone screen (FR53, phase E1):
/// the question of which track to edit, the alerts on the way to the editor,
/// and the editor's own screen, which covers everything until it is closed.
/// The Mac opens a window for each book; the phone has one window, so the
/// root shows what the hub publishes (`PhoneAudioEditorHub`), and a Library
/// row only hands its book to `AudioEditorLauncher.edit`.
struct PhoneAudioEditorPresentations: ViewModifier {
    /// What is presented.
    @ObservedObject private var hub: PhoneAudioEditorHub

    /// The presentations of the app's hub.
    init() {
        hub = PhoneAudioEditorHub.shared
    }

    func body(content: Content) -> some View {
        content
            // Which track: the phone's sheet of choices, titled as the Mac's
            // pop-up is labeled. Its answer is handed on once it has closed.
            .sheet(item: $hub.trackQuestion, onDismiss: { hub.trackQuestionClosed() }, content: { question in
                PhoneChoiceSheet(
                    title: AudioEditorWording.trackLabel,
                    choices: question.choices,
                    selected: nil,
                    onChoose: { hub.chooseTrack(at: $0) }
                )
            })
            // Why the editor couldn't open, or whether to start a history
            // that can't be read over, in the Mac's words.
            .phoneAlert(hub.alert?.title ?? "", isPresented: isShowingAlert, presenting: hub.alert) { shown in
                switch shown {
                case .failure:
                    Button(AudioEditorWording.okButton, role: .cancel) {}
                case .startOver:
                    Button(AudioEditorWording.startOverButton, role: .destructive) {
                        hub.answerStartOver(true)
                    }
                    Button(AudioEditorWording.cancelButton, role: .cancel) {
                        hub.answerStartOver(false)
                    }
                }
            } message: { shown in
                Text(shown.message)
            }
            // The editor. It is closed only by its own Close, which asks
            // about unsaved edits first: the binding never closes it.
            .fullScreenCover(item: editorScreen, onDismiss: { hub.screenDismissed() }, content: { screen in
                PhoneAudioEditorView(screen: screen, hub: hub)
            })
    }

    /// Whether an alert shows; dismissing it answers a question still
    /// waiting with no.
    private var isShowingAlert: Binding<Bool> {
        Binding(
            get: { hub.alert != nil },
            set: { isPresented in
                if !isPresented { hub.alertClosed() }
            }
        )
    }

    /// The editor's screen, to read: the hub alone opens and closes it.
    private var editorScreen: Binding<PhoneAudioEditorScreen?> {
        Binding(get: { hub.screen }, set: { _ in })
    }
}

extension View {
    /// The audio editor's presentations, over this view.
    func phoneAudioEditorPresentations() -> some View {
        modifier(PhoneAudioEditorPresentations())
    }
}

// MARK: - Joining the Hub to the App

/// Gives the audio editor's hub what the iPhone app has for it, once, at
/// launch (FR53, phase E1): the session's readers, the audio session, the
/// life cycle's holds, and word of the app leaving the front and of the
/// audio session's interruptions.
@MainActor
enum PhoneAudioEditorWiring {
    /// The observer of the audio session's interruptions, kept for the app's
    /// life.
    private static var interruptionObserver: NSObjectProtocol?
    /// What the editor's sentences are said through, and its punch-ins'
    /// count-in, kept for the app's life.
    private static let cue = PhonePunchInCue()

    /// Joins the app's hub to `model`.
    static func install(on model: PhoneAppModel) {
        let hub = PhoneAudioEditorHub.shared
        let session = model.session
        // The reader's screen is left too when it showed the book, as when
        // Edit Audio… was chosen in the reader's Book Actions (FR61).
        hub.closeReader = { [weak model] bookID in model?.closeReader(ofBook: bookID) }
        // Paused and left paused: an editing session is long, and a book that
        // played on by itself as the editor closed would startle.
        hub.pausePlayingBook = { [weak session] in _ = session?.pauseBookForPreview() }
        hub.audioMayStart = { PhoneAudioSession.shared.audioMayStart() }
        hub.audioEnded = { PhoneAudioSession.shared.deactivateIfIdle() }
        hub.beginHold = { [lifeCycle = model.lifeCycle] name in lifeCycle.beginHold(name) }
        // A save or an export goes on with the phone locked, shown on the
        // Lock Screen, as a book's export does.
        hub.tasking = .platform
        // The editor's sentences go through the cue, whose count-in waits
        // for VoiceOver to finish the last of them before its tone.
        hub.announce = { cue.say($0) }
        hub.makeRecorder = { .system(countIn: { await cue.countIn() }) }
        // A punch-in records under the record-and-play category, the only
        // one that lists a microphone, and the editor plays under the
        // reader's again once the take has ended. Every book was paused as
        // the editor opened, so the category never changes under one.
        hub.beginRecordingHold = { PhoneAudioSession.shared.beginRecordingHold() }
        hub.endRecordingHold = { PhoneAudioSession.shared.endRecordingHold() }
        // A call, Siri, or a change of the audio hardware during a punch-in:
        // its take is kept, and its capture started again where it can be.
        PhoneAudioSession.shared.punchInEventHandler = { [weak hub] event in hub?.heard(event) }
        // The media commands of the lock screen, headphones, and AirPods are
        // the editor's while it is open, and the lock screen's skip buttons
        // name its ten seconds (FU18).
        let media = NowPlayingService.shared
        media.actionBeforeReaders = { [weak hub] in hub?.action(for: $0) }
        media.commandsBeforeReaders = { [weak hub] in hub?.mediaCommands }
        hub.mediaCommandsChanged = { media.applyPhoneRemoteCommands() }
        model.lifeCycle.onDidEnterBackground { [weak hub] in
            hub?.appLeftForeground()
        }
        // A call or Siri stops the audio; the editor is paused where it is.
        // Posted on the main thread, and read there for its type alone.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak hub] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { hub?.audioInterrupted() }
        }
    }
}
