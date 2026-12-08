import AppKit
import TextMouthBase

// MARK: - The Editor's Windows

extension AudioEditorWindowController: AudioEditorWindowing {}

// MARK: - The App's Way In

extension AudioEditorLauncher {
    /// The app's way in: opens the editor on `book`, in `library`, asked
    /// from `window`, as the type describes.
    static func edit(_ book: Book, in library: LibraryViewModel, from window: NSWindow?) {
        Task {
            _ = await open(book, in: library, from: window, controller: AudioEditorWindowController.shared, services: .app)
        }
    }
}

// MARK: - The App's Services

extension AudioEditorLauncher.Services {
    /// The app's: alerts on the window asked from, the reader closing on
    /// its notification, the real edit session, and a window of the shared
    /// controller playing through AVFoundation.
    static var app: AudioEditorLauncher.Services {
        AudioEditorLauncher.Services(
            readTracks: { try AudioEditorTracks.of($0) },
            chooseTrack: AudioEditorAlerts.chooseTrack,
            confirmStartOver: AudioEditorAlerts.confirmStartOver,
            closeReader: { bookID in
                NotificationCenter.default.post(name: .closeReaderForAudioEditing, object: bookID)
            },
            openSession: { bookID, audioFile, library, startingOver in
                try await AudioEditSession.open(bookID: bookID, audioFile: audioFile, in: library, startingOver: startingOver)
            },
            present: { book, track, session, closedReader in
                let controller = AudioEditorWindowController.shared
                let model = AudioEditorModel(
                    bookID: book.id,
                    bookTitle: book.title,
                    trackTitle: track?.title,
                    session: session,
                    player: AVAudioEditorPlayer(),
                    store: TextMouthRuntime.current.preferences,
                    recorder: .system(),
                    announce: { [weak controller] sentence in
                        VoiceOverAnnouncer.announce(sentence, from: controller?.window(for: book.id))
                    }
                )
                model.reopensReaderOnClose = closedReader
                controller.show(model)
                Task { await model.loadPreview() }
            },
            announce: { sentence, window in
                VoiceOverAnnouncer.announce(sentence, from: window)
            },
            showFailure: AudioEditorAlerts.showFailure
        )
    }
}

// MARK: - The App's Questions

/// The questions the launcher asks in the app, as alerts: sheets on the
/// window asked from, or windows of their own when there is none. An alert
/// is a native dialog VoiceOver reads as it opens, its buttons and its
/// pop-up each labelled.
@MainActor
enum AudioEditorAlerts {
    /// Asks which of `tracks` of `book` to edit, in a pop-up listing them by
    /// their chapter names; nil when cancelled.
    static func chooseTrack(_ book: Book, _ tracks: [AudioEditorTrack], _ window: NSWindow?) async -> AudioEditorTrack? {
        let alert = NSAlert()
        alert.messageText = AudioEditorWording.chooseTrackQuestion(book: book.title)
        alert.informativeText = AudioEditorWording.chooseTrackExplanation
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26), pullsDown: false)
        for (index, track) in tracks.enumerated() {
            // Numbered, so two tracks of one name stay apart.
            popUp.addItem(withTitle: "\(index + 1). \(track.title)")
        }
        popUp.setAccessibilityLabel(AudioEditorWording.trackLabel)
        alert.accessoryView = popUp
        alert.addButton(withTitle: AudioEditorWording.editButton)
        // AppKit gives the button titled Cancel the Escape key.
        alert.addButton(withTitle: AudioEditorWording.cancelButton)
        alert.window.initialFirstResponder = popUp
        guard await run(alert, on: window) == .alertFirstButtonReturn else { return nil }
        let index = popUp.indexOfSelectedItem
        return tracks.indices.contains(index) ? tracks[index] : nil
    }

    /// Asks whether to start `book`'s edit history over.
    static func confirmStartOver(_ book: Book, _ window: NSWindow?) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AudioEditorWording.historyUnusableQuestion(book: book.title)
        alert.informativeText = AudioEditorWording.historyUnusableExplanation
        alert.addButton(withTitle: AudioEditorWording.startOverButton)
        alert.addButton(withTitle: AudioEditorWording.cancelButton)
        return await run(alert, on: window) == .alertFirstButtonReturn
    }

    /// Shows `message`, why the editor couldn't open, with OK.
    static func showFailure(_ message: String, _ window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AudioEditorWording.openFailedTitle
        alert.informativeText = message
        alert.addButton(withTitle: AudioEditorWording.okButton)
        Task { _ = await run(alert, on: window) }
    }

    /// Shows `alert` as a sheet on `window`, or on its own without one, and
    /// returns the button pressed.
    static func run(_ alert: NSAlert, on window: NSWindow?) async -> NSApplication.ModalResponse {
        guard let window, window.isVisible, window.attachedSheet == nil else {
            return alert.runModal()
        }
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                continuation.resume(returning: response)
            }
        }
    }
}
