import SwiftUI

// MARK: - Adding From a Web Address (FR67)

extension Notification.Name {
    /// Library > Add from URL…, and the Add to Library sheet's choice: the
    /// key Library window opens its Add from URL sheet.
    static let addFromURL = Notification.Name("addFromURL")
}

/// The work of the Add from URL… sheet (FR67), on the Mac and the iPhone:
/// the address typed or pasted, the warnings it calls for, the duplicate
/// check, and the fetch, whose file is then handed to the library's import
/// like a file chosen in Open Book….
///
/// The sheet stays while the address is fetched, and says so; a failure
/// keeps the sheet and the address, and says why in the feed engine's one
/// wording (`WebFetchError.message(about:)`). Once the file is fetched the
/// sheet closes (`isAdded`), and the import goes on as every import does,
/// with its own progress, duplicate question, and failure alert.
@MainActor
final class AddFromURLModel: ObservableObject, Identifiable {
    /// The address as typed or pasted.
    @Published var address = ""
    /// Whether the address is being fetched now.
    @Published private(set) var isWorking = false
    /// Why the last attempt added nothing, until the listener changes the
    /// address or tries again.
    @Published var failureMessage: String?
    /// Whether the fetched file was handed to the library's import, after
    /// which the owner closes the sheet.
    @Published private(set) var isAdded = false

    /// The library the book is added to.
    let library: LibraryViewModel
    /// The library folder the book goes in: the one the window shows.
    let folderPath: String
    /// The Library window the sheet is in, which asks the import's questions.
    let origin: ImportOrigin?
    /// The network asked: the app's, unless a test passes a stubbed one.
    private let network: FeedNetwork
    /// Speaks what the sheet says while it works, for VoiceOver.
    private let announce: @MainActor (String) -> Void
    /// The fetch under way, which Cancel stops.
    private var fetch: Task<Void, Never>?
    /// How long the address stays as it is before its warnings are said: a
    /// pause in typing, so that no warning is said over the letters
    /// VoiceOver echoes while an address is still being typed (its first
    /// letter alone reads as a name on the listener's own network).
    private let notePause: Duration
    /// The warnings the address called for when they were last said.
    private var notesSaid: [String] = []
    /// The wait before the warnings are said, which each change of the
    /// address starts again.
    private var noteWait: Task<Void, Never>?

    /// A sheet adding to `library`, into the folder at `folderPath`, from
    /// the Library window `origin`, saying what happens through `announce`:
    /// VoiceOver, unless a test listens instead; the address's warnings are
    /// said once it has stayed as it is for `notePause`.
    init(
        library: LibraryViewModel,
        folderPath: String,
        origin: ImportOrigin? = nil,
        network: FeedNetwork = .app,
        notePause: Duration = .seconds(1),
        announce: @escaping @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    ) {
        self.library = library
        self.folderPath = folderPath
        self.origin = origin
        self.network = network
        self.notePause = notePause
        self.announce = announce
    }

    /// The web address the text typed names, as Add Feed reads one (https
    /// when no scheme is given), or nil when it names none.
    var url: URL? {
        FeedAddress.normalized(address)
    }

    /// The warnings the address calls for: plain http, and the listener's
    /// own network; none while it names no address.
    var notes: [String] {
        url.map(AddFromURLWording.notes(for:)) ?? []
    }

    /// Whether Add can run: with an address, and not while one is fetched.
    var canAdd: Bool {
        !isWorking && url != nil
    }

    /// The address changed: its warnings are said once it has stayed as it
    /// is for `notePause`, as when typing pauses or an address is pasted,
    /// and only those not said for the address before it. Returns the wait,
    /// which tests await.
    @discardableResult
    func addressChanged() -> Task<Void, Never> {
        noteWait?.cancel()
        let pause = notePause
        let wait = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.sayNewNotes()
        }
        noteWait = wait
        return wait
    }

    /// Says, in one announcement, the warnings the address calls for that
    /// were not said for the address before it, and then `then`, if given;
    /// says nothing when there is nothing to say.
    private func sayNewNotes(then: String? = nil) {
        let notes = self.notes
        let new = notes.filter { !notesSaid.contains($0) }
        notesSaid = notes
        let sentences = new + (then.map { [$0] } ?? [])
        if !sentences.isEmpty {
            announce(SentenceWording.joined(sentences))
        }
    }

    /// Fetches the address and hands its file to the library's import, and
    /// returns the work, which tests await. An address a book of the
    /// library already came from adds nothing, and the sheet says which
    /// book (the duplicate check), before anything is fetched, and again
    /// after a permanent redirect led to such an address. Does nothing
    /// while a fetch runs.
    @discardableResult
    func add() -> Task<Void, Never>? {
        guard canAdd, let url else { return nil }
        failureMessage = nil
        if let existing = library.bookAdded(fromWebAddress: url) {
            fail(AddFromURLWording.alreadyAdded(bookTitle: existing.title))
            return nil
        }
        isWorking = true
        // A warning not said yet, as when Add follows a paste at once, is
        // said before the work.
        noteWait?.cancel()
        sayNewNotes(then: AddFromURLWording.working)
        let host = FeedHost.of(url)
        let logHost = FeedHost.logName(url)
        let work = Task {
            defer { isWorking = false }
            do {
                guard case .download(let download) = try await WebFetcher.fetch(
                    WebSource(address: url), conditional: false, network: network
                ) else { return }
                // Cancel closed the sheet meanwhile: nothing is added.
                guard !Task.isCancelled else {
                    WebFetcher.discard(download)
                    return
                }
                if let existing = library.bookAdded(fromWebAddress: download.source.address) {
                    WebFetcher.discard(download)
                    fail(AddFromURLWording.alreadyAdded(bookTitle: existing.title))
                    return
                }
                DiagnosticLog.event(.import, "\(Self.addedLogTag): \(logHost): fetched \(download.file.pathExtension)")
                library.importWebDownload(download, toFolder: folderPath, from: origin)
                isAdded = true
            } catch {
                guard !Task.isCancelled else { return }
                let failure = error as? WebFetchError ?? .fetch(.from(error, host: host))
                DiagnosticLog.event(.import, "\(Self.addFailedLogTag): \(logHost): \(failure.logName)")
                fail(failure.message(about: host))
            }
        }
        fetch = work
        return work
    }

    /// Stops the fetch under way, and any warning still to be said, as the
    /// sheet closes on Cancel.
    func cancel() {
        fetch?.cancel()
        fetch = nil
        noteWait?.cancel()
    }

    /// Shows `message` in the sheet and says it once.
    private func fail(_ message: String) {
        failureMessage = message
        announce(message)
    }

    /// The tag that begins the log line of a file fetched from a web address
    /// for its import, naming the server by its host alone.
    nonisolated static let addedLogTag = "WEB_ADDED"

    /// The tag that begins the log line of a web address that could not be
    /// fetched, with why.
    nonisolated static let addFailedLogTag = "WEB_ADD_FAILED"
}

// MARK: - What Both Sheets Do

/// What the Mac's and the iPhone's Add from URL sheets both do around their
/// controls (FR67): a failure is cleared once the address changes, the
/// address's warnings are said once typing pauses
/// (`AddFromURLModel.addressChanged()`), and the owner is told once the file
/// is handed to the import.
struct AddFromURLSheetBehaviour: ViewModifier {
    /// The sheet's work.
    @ObservedObject var model: AddFromURLModel
    /// Called once the file is handed to the import; the owner closes the sheet.
    let onAdded: () -> Void

    func body(content: Content) -> some View {
        content
            .clearingFailure($model.failureMessage, whenChanged: model.address)
            .onChange(of: model.address) { _, _ in
                model.addressChanged()
            }
            .onChange(of: model.isAdded) { _, added in
                if added {
                    onAdded()
                }
            }
    }
}

// MARK: - The Mac's Sheet

/// The Add from URL sheet (FR67): a heading; the address field, which
/// VoiceOver's focus and the keyboard start in; its help line; the warnings
/// the address calls for, each a line VoiceOver reads after the field and
/// hears once typing pauses; a failure, beside the address that caused it;
/// and Add, which Return presses, and Cancel, which Escape presses.
struct AddFromURLSheet: View {
    /// The sheet's work.
    @ObservedObject var model: AddFromURLModel
    /// Called once the file is handed to the import; the owner closes the sheet.
    let onAdded: () -> Void
    /// Called on Cancel; the owner closes the sheet.
    let onCancel: () -> Void

    /// Whether the address field has keyboard focus.
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(AddFromURLWording.sheetTitle)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            Text(AddFromURLWording.addressLabel)
                .accessibilityHidden(true)
            TextField(AddFromURLWording.addressLabel, text: $model.address)
                .textFieldStyle(.roundedBorder)
                .focused($addressFocused)
                .disabled(model.isWorking)
                .accessibilityLabel(AddFromURLWording.addressLabel)
                .accessibilityHint(AddFromURLWording.addressHelp)
                .accessibilityIdentifier(voiceOverFocusID)
                .background(VoiceOverFocus(delay: 1.2))
            Text(AddFromURLWording.addressHelp)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(model.notes, id: \.self) { note in
                Text(note)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            OperationFailureNotice(message: model.failureMessage)

            if model.isWorking {
                SheetWorkIndicator(label: AddFromURLWording.working)
            }

            HStack {
                Button(AddFromURLWording.cancel) {
                    model.cancel()
                    onCancel()
                }
                .keyboardShortcut(KeyboardShortcut.cancelAction)
                Spacer()
                Button(AddFromURLWording.addButton) {
                    model.add()
                }
                .keyboardShortcut(KeyboardShortcut.defaultAction)
                .disabled(!model.canAdd)
            }
        }
        .padding()
        .frame(width: 480)
        .navigationTitle(AddFromURLWording.sheetTitle)
        .modifier(AddFromURLSheetBehaviour(model: model, onAdded: onAdded))
        .onAppear {
            // After the sheet's own animation, as the Add Feed sheet does.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                addressFocused = true
            }
        }
    }
}

// MARK: - The Window's Part

/// A Library window's part in Add from URL… (FR67): it takes the command
/// (the Library menu's, the Add to Library sheet's, or the key the listener
/// gave it) when the window takes commands, and shows the sheet on the
/// window. The book goes in the folder the window shows.
struct LibraryAddFromURLSupport: ViewModifier {
    /// The library the window shows.
    let library: LibraryViewModel
    /// The window, once known.
    let hostWindow: PlatformWindow?
    /// The path of the folder the window shows; "" for the top level.
    let folderPath: String
    /// Whether this window takes the menu command `notification` posts.
    let takesCommand: (Notification) -> Bool

    /// The sheet's work while the sheet shows.
    @State private var model: AddFromURLModel?

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .addFromURL)) { notification in
                // A sheet already open stays as it is.
                guard takesCommand(notification), model == nil else { return }
                model = AddFromURLModel(library: library, folderPath: folderPath, origin: ImportOrigin(window: hostWindow))
            }
            .sheet(item: $model) { shown in
                AddFromURLSheet(model: shown, onAdded: { model = nil }, onCancel: { model = nil })
            }
    }
}
