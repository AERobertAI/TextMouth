import SwiftUI
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

#if os(macOS)
/// The Book menu acts on a single selection. A row's menu can instead
/// name its own book. Both present the same sheet in the window that asked.
struct LibraryPasswordSupport: ViewModifier {
    let library: LibraryViewModel
    let window: PlatformWindow?
    let book: Book?
    let takesCommand: (Notification) -> Bool
    @Binding var request: BookPasswordRequest?

    /// Do not offer the command for a selection of several books.
    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.setBookPasswordTitle, book.flatMap(BookPasswordRequest.init)?.title)
            .onReceive(NotificationCenter.default.publisher(for: .setBookPassword)) { notification in
                if takesCommand(notification) { request = book.flatMap(BookPasswordRequest.init) }
            }
            .sheet(item: $request) { target in
                BookPasswordPanel(request: target, library: library, window: window)
            }
    }
}
#endif

/// One selection and one action, even if the selection changes under the
/// sheet. The library checks the actual file off the main thread before
/// showing any fields. A native password must first be removed as usual.
struct BookPasswordRequest: Identifiable {
    let book: Book
    let changing: Bool
    var id: UUID { book.id }
    var button: String { changing ? ProtectionWording.change : ProtectionWording.protect }
    var title: String { RemovalText.withEllipsis(button) }

    /// Making a menu must never fetch the book. Keep the command for
    /// audiobooks and cloud-only books so it can explain the restriction.
    init?(_ book: Book) {
        let scheme = book.format.isAudio ? nil : ProtectionDetector.keptScheme(ofFileAt: book.bookFileURL)
        guard scheme == nil || scheme == .sealed else { return nil }
        self.book = book
        changing = scheme == .sealed
    }
}

/// Protect with Password and Change Password in both apps (FR41).
/// No field takes focus over the warning. A refusal has only Close.
struct BookPasswordPanel: View {
    let request: BookPasswordRequest
    let library: LibraryViewModel
    var window: PlatformWindow?
    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var refusal: String?
    @State private var needsCurrent = false
    @State private var current = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var showsPassword = false
    @State private var remembers = true
    @State private var saving = false
    @State private var failure: String?

    /// No swipe or keyboard dismissal during a save. Its outcome belongs
    /// to this sheet, including a possible failure of Remember alone.
    var body: some View {
        panel.passwordPanel(showing: $showsPassword)
            .interactiveDismissDisabled(saving)
            .task {
                refusal = await library.protectionRefusal(for: request.book, changing: request.changing)
                guard !Task.isCancelled else { return }
                if let refusal {
                    VoiceOverAnnouncer.announce(refusal, from: window)
                } else {
                    needsCurrent = request.changing && !UnlockedSources.isUnlocked(request.book.bookFileURL)
                    ready = true
                }
            }
            #if os(iOS)
            .phoneSheetEscape { cancel() }
            #else
            .accessibilityAction(.escape) { cancel() }
            #endif
    }

    /// Warning and explanation precede every field in reading order. The
    /// title identifies the book even for a command from the library.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.book.title).sectionHeading(.title2)
            if let refusal {
                Text(refusal).accessibilityIdentifier("protect.refusal")
            } else if ready {
                Text(ProtectionWording.cannotRecover).accessibilityIdentifier("protect.warning")
                Text(ProtectionWording.ownCopy)
                if needsCurrent {
                    field(ProtectionWording.currentPassword, $current, "protect.current", isCurrent: true)
                }
                field(ProtectionWording.newPassword, $password, "protect.new")
                field(ProtectionWording.repeatPassword, $repeated, "protect.repeat")
                    .onSubmit(submit)
                if let failure {
                    Text(failure).accessibilityIdentifier("protect.failure")
                }
                PasswordToggles(showsPassword: $showsPassword, remembers: $remembers, identifier: "protect")
                    #if os(iOS)
                    .frame(minHeight: 28)
                    #endif
                if saving { Text(ProtectionWording.changing) }
            }
            PasswordToggles.buttonLayout {
                Button(refusal == nil ? ProtectionWording.cancel : CommonWording.close, role: .cancel, action: cancel)
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                    .accessibilityIdentifier("protect.cancel")
                if ready {
                    Button(request.button, action: submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!complete)
                        .accessibilityIdentifier("protect.save")
                }
            }
        }
        .disabled(saving)
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: 480, alignment: .leading)
        #if os(macOS)
        .frame(width: 480)
        #endif
        .escapeInFieldsPressesCancel()
    }

    /// Plain and secure fields have the same spoken name. Keep the label
    /// visible when typing, including with the passwords shown as dots.
    private func field(_ title: String, _ text: Binding<String>, _ identifier: String, isCurrent: Bool = false) -> some View {
        VStack(alignment: .leading) {
            Text(title).accessibilityHidden(true)
            Group {
                if showsPassword { TextField(title, text: text) }
                else { SecureField(title, text: text) }
            }
            .privacySensitive()
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
            #if os(iOS)
            .textContentType(isCurrent ? .password : .newPassword)
            .textInputAutocapitalization(.never)
            #endif
        }
    }

    /// Empty passwords are never submitted, including by Return.
    private var complete: Bool {
        (!needsCurrent || !current.isEmpty) && !password.isEmpty && !repeated.isEmpty
    }

    /// Escape, a two-finger scrub and Cancel all leave the file alone.
    private func cancel() {
        if !saving { dismiss() }
    }

    /// Compare only the two typed strings here. The file authenticates
    /// the current password. Keep a failed attempt available to correct.
    private func submit() {
        guard ready, complete, !saving else { return }
        guard password == repeated else {
            failure = ProtectionWording.mismatch
            VoiceOverAnnouncer.announce(ProtectionWording.mismatch, from: window)
            return
        }
        failure = nil
        saving = true
        Task {
            let result = await library.setPassword(
                of: request.id, changing: request.changing, current: needsCurrent ? Secret(current) : nil,
                password: Secret(password), remember: remembers
            )
            saving = false
            switch result {
            case .failure(let message):
                failure = message
                VoiceOverAnnouncer.announce(message, from: window)
            case .success(let message):
                current = ""
                password = ""
                repeated = ""
                if message == ProtectionWording.notRemembered {
                    // A successful save must never be offered again when
                    // the Keychain alone failed. Leave its warning to read.
                    ready = false
                    refusal = message
                    VoiceOverAnnouncer.announce(ProtectionWording.notRemembered, from: window)
                } else {
                    dismiss()
                    if let message { VoiceOverAnnouncer.announceAfterSheetCloses(message, from: window) }
                }
            }
        }
    }
}
