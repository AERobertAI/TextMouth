import SwiftUI
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers
import UniformTypeIdentifiers

// MARK: - Adding From a Web Address (FR67)

extension Notification.Name {
    /// Library > Add from URL…, and the Add to Library sheet's choice: the
    /// key Library window opens its Add from URL sheet.
    static let addFromURL = Notification.Name("addFromURL")
    /// Posted by Book > Reload from Web and by the command's key, when the
    /// user gave it one (FR69): the key reader reloads its book, and the
    /// Library window that takes it reloads its selected book.
    static let reloadFromWeb = Notification.Name("reloadFromWeb")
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
    /// A sync can put another folder at that path while the sheet is open.
    private let folderID: UUID?
    /// Whether the book also joins the end of the reading list: the window
    /// shows the Reading List, as for a file chosen there (FU64).
    let addsToReadingList: Bool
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

    /// Why the sheet opened with nothing filled in, for a link from another
    /// program that it can't use (FR73): shown as a failure from the start,
    /// and still to be said (`sayRefusalAtOpening(onceLanded:)`).
    private var refusalToSay: String?

    /// A sheet adding to `library`, into the folder at `folderPath` and, with
    /// `addsToReadingList`, onto the reading list, from the Library window
    /// `origin`, saying what happens through `announce`:
    /// VoiceOver, unless a test listens instead; the address's warnings are
    /// said once it has stayed as it is for `notePause`. With `refusal`, it
    /// opens empty and shows that as its failure.
    init(
        library: LibraryViewModel,
        folderPath: String,
        addsToReadingList: Bool = false,
        address: URL? = nil,
        refusal: String? = nil,
        origin: ImportOrigin? = nil,
        network: FeedNetwork = .app,
        notePause: Duration = .seconds(1),
        announce: @escaping @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    ) {
        self.library = library
        self.folderPath = folderPath
        self.folderID = library.library.folders.first { $0.fullPath == folderPath }?.id
        self.addsToReadingList = addsToReadingList
        // A paste or drop fills the field. Only Add starts the fetch.
        self.address = address?.absoluteString ?? ""
        self.origin = origin
        self.network = network
        self.notePause = notePause
        self.announce = announce
        failureMessage = refusal
        refusalToSay = refusal
    }

    /// Says, once, why the sheet opened with nothing filled in, when it did:
    /// after VoiceOver has landed in the sheet, whose landing would cut the
    /// sentence off (`onceLanded`, which a test replaces).
    func sayRefusalAtOpening(
        onceLanded: (@escaping @MainActor () -> Void) -> Void = { VoiceOverAnnouncer.onceLanded($0) }
    ) {
        guard let words = refusalToSay else { return }
        refusalToSay = nil
        onceLanded { [announce] in announce(words) }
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

    /// Refuse a missing or replaced folder before asking the server and
    /// again before giving the file to the importer. Root has no folder row.
    private func destinationIsCurrent() -> Bool {
        guard folderPath.isEmpty || library.library.folders.contains(where: {
            $0.id == folderID && $0.fullPath == folderPath
        }) else {
            fail(MoveToLibraryError.folderMissing.localizedDescription)
            return false
        }
        return true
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
    /// library already came from is fetched all the same, and its import
    /// asks what a duplicate file's asks (Replace Existing, Keep Both, or
    /// neither; FU24): the new copy of a web page is read as that book is,
    /// so Replace Existing does what Reload does. Does nothing while a
    /// fetch runs.
    @discardableResult
    func add() -> Task<Void, Never>? {
        guard canAdd, let url else { return nil }
        noteWait?.cancel()
        guard destinationIsCurrent() else { return nil }
        failureMessage = nil
        isWorking = true
        // A warning not said yet, as when Add follows a paste at once, is
        // said before the work.
        sayNewNotes(then: AddFromURLWording.working)
        let host = FeedHost.of(url)
        let logHost = FeedHost.logName(url)
        let work = Task {
            defer { isWorking = false }
            do {
                guard case .download(let download) = try await WebFetcher.fetch(
                    WebSource(address: url), conditional: false, network: network
                ) else { return }
                // Cancel closes the sheet silently. A changed destination
                // keeps the address and says why nothing was imported.
                guard !Task.isCancelled, destinationIsCurrent() else {
                    WebFetcher.discard(download)
                    return
                }
                // A book already added from this address: its copy is read as it is, and the import asks.
                let existing = library.bookAdded(fromWebAddress: download.source.address) ?? library.bookAdded(fromWebAddress: url)
                DiagnosticLog.event(.import, "\(Self.addedLogTag): \(logHost): fetched \(download.file.pathExtension)")
                library.importWebDownload(
                    download, toFolder: folderPath, from: origin, addingToReadingList: addsToReadingList,
                    reading: existing.flatMap { $0.offersHTMLReadingChoice ? $0.standingHTMLReading : nil } ?? .article
                )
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
            // A paste or drop can fill the field before the sheet appears.
            .onChange(of: model.address, initial: !model.address.isEmpty) { _, _ in
                model.addressChanged()
            }
            .onChange(of: model.isAdded) { _, added in
                if added {
                    onAdded()
                }
            }
            .onAppear { model.sayRefusalAtOpening() }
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
            Text(AddFromURLWording.sheetTitle).sectionHeading()

            Text(AddFromURLWording.addressLabel)
                .accessibilityHidden(true)
            TextField(AddFromURLWording.addressLabel, text: $model.address)
                .textFieldStyle(.roundedBorder)
                .focused($addressFocused)
                .disabled(model.isWorking)
                .accessibilityLabel(AddFromURLWording.addressLabel)
                .accessibilityHint(AddFromURLWording.addressHelp)
                .modifier(InitialVoiceOverFocusModifier(isTarget: true, takesKeyboard: { addressFocused = true }))
            Text(AddFromURLWording.addressHelp).secondaryCaption(wraps: true, hierarchical: true)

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
                Button(CommonWording.cancel) {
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
        .escapeInFieldsPressesCancel()
        .modifier(AddFromURLSheetBehaviour(model: model, onAdded: onAdded))
    }
}

// MARK: - Reload from Web in a Library Window (FR69)

/// A Library window's part in Reload from Web (FR69): it publishes whether
/// the Book menu's command is offered for its selection (one book, added
/// from a web address), and takes the command, from the menu or by the key
/// the listener gave it, when the window takes commands. VoiceOver hears
/// what the reload came to, from this window.
struct LibraryWebReloadSupport: ViewModifier {
    /// The library the window shows.
    let library: LibraryViewModel
    /// The window, once known.
    let hostWindow: PlatformWindow?
    /// The books selected in the window.
    let selectedBooks: [Book]
    /// Whether this window takes the menu command `notification` posts.
    let takesCommand: (Notification) -> Bool

    /// The one book selected, when it is one; the command acts on no
    /// selection of several, as Book Settings acts on one book.
    private var selectedBook: Book? {
        selectedBooks.count == 1 ? selectedBooks.first : nil
    }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.canReloadBookFromWeb, selectedBook?.offersWebReload ?? false)
            .onReceive(NotificationCenter.default.publisher(for: .reloadFromWeb)) { notification in
                guard takesCommand(notification) else { return }
                guard let book = selectedBook else {
                    VoiceOverAnnouncer.announce(WebSourceWording.notFromWeb, from: hostWindow)
                    return
                }
                Self.reload(book, in: library, from: hostWindow)
            }
    }

    /// Reloads `book` from its web address, saying what came of it from
    /// `window`: what the row's menu item does too.
    static func reload(_ book: Book, in library: LibraryViewModel, from window: PlatformWindow?) {
        Task {
            await library.reloadFromWebSayingOutcome(bookID: book.id) { VoiceOverAnnouncer.announce($0, from: window) }
        }
    }
}

// MARK: - The Window's Part

/// A Library window's part in Add from URL… (FR67): it takes the command
/// (the Library menu's, the Add to Library sheet's, or the key the listener
/// gave it) when the window takes commands, and shows the sheet on the
/// window. The book goes in the folder the window shows, and onto the reading
/// list when the window shows the Reading List (FU64).
struct LibraryAddFromURLSupport: ViewModifier {
    /// The library the window shows.
    let library: LibraryViewModel
    /// The window, once known.
    let hostWindow: PlatformWindow?
    /// The path of the folder the window shows; "" for the top level.
    let folderPath: String
    /// Whether the window shows the Reading List, so the book joins that list.
    let addsToReadingList: Bool
    /// Whether this window takes the menu command `notification` posts.
    let takesCommand: (Notification) -> Bool

    /// The sheet's work while the sheet shows.
    @State private var model: AddFromURLModel?

    func body(content: Content) -> some View {
        takingAddresses(content)
            .onReceive(NotificationCenter.default.publisher(for: .addFromURL)) { notification in
                guard takesCommand(notification) else { return }
                // A sheet already open stays as it is, whoever asks.
                if notification.userInfo?[AddLink.isLinkKey] != nil { takeWaitingLink() } else { open() }
            }
            // At a launch for a link the router chooses the window before its
            // list is there to hear of it.
            .onAppear(perform: takeWaitingLink)
            .sheet(item: $model) { shown in
                AddFromURLSheet(model: shown, onAdded: { model = nil }, onCancel: { model = nil })
            }
    }

    /// Opens the sheet for the link from another program that waits for a
    /// Library window (FR73, `AddLink.takeWaiting()`), if one does: with its
    /// address filled in, or empty and saying why it has none. Never over
    /// another sheet of this window, which may hold unsaved text, its own
    /// Add from URL among them: the link is then dropped, and not kept for
    /// a window that comes up later. VoiceOver hears to close that sheet
    /// first, a moment after the link has brought the window to the front.
    private func takeWaitingLink() {
        guard let link = AddLink.takeWaiting() else { return }
        guard model == nil, !windowHasSheet else {
            DiagnosticLog.event(.import, "\(AddLink.ignoredLogTag): a sheet is open in the Library window")
            return VoiceOverAnnouncer.announceAfterSheetCloses(ReaderViewWording.closeThisFirst, from: hostWindow)
        }
        open(with: link.address, refusal: link.address == nil ? AddLink.refusal : nil)
    }

    /// Whether a sheet is up on this window already, on the Mac. The
    /// iPhone's link goes through its hub, which looks itself.
    private var windowHasSheet: Bool {
        #if os(macOS)
        hostWindow?.attachedSheet != nil
        #else
        false
        #endif
    }

    /// Opens the sheet, holding `address` when one was dropped, pasted, or
    /// handed over in a link; the listener presses Add, as in a sheet opened
    /// empty. With `refusal`, a link's that can't be used, the sheet shows
    /// and says it. A sheet already open stays as it is.
    private func open(with address: URL? = nil, refusal: String? = nil) {
        guard model == nil else { return }
        model = AddFromURLModel(
            library: library, folderPath: folderPath, addsToReadingList: addsToReadingList,
            address: address, refusal: refusal, origin: ImportOrigin(window: hostWindow)
        )
    }

    /// `content` taking a web address dragged onto the Library window or
    /// pasted into it (Edit > Paste, while its list has the keyboard), on
    /// the Mac (FR69): either opens the sheet with the address filled in.
    /// A dragged file is not taken here, nor is text that names no address,
    /// and a paste of either says so.
    @ViewBuilder
    private func takingAddresses(_ content: Content) -> some View {
        #if os(macOS)
        content
            .onDrop(of: [.url], delegate: WebAddressDrop { open(with: $0) }) // lint-ok: the keyboard's ways are Edit > Paste here and Library > Add from URL…
            .onPasteCommand(of: [.url, .utf8PlainText, .plainText]) { providers in
                Self.paste(providers, in: hostWindow) { open(with: $0) }
            }
        #else
        content
        #endif
    }

    /// Hands the web address among `providers`, what Edit > Paste brought, to `open`. Of anything else VoiceOver says in
    /// `window` that it is none, as on the iPhone: the paste once ended without a word.
    static func paste(_ providers: [NSItemProvider], in window: PlatformWindow?, opening open: @escaping @MainActor (URL) -> Void) {
        WebAddressDrop.loadAddress(from: providers, onFailure: {
            VoiceOverAnnouncer.announce(AddFromURLWording.noAddressPasted, from: window)
        }, then: open)
    }
}

// MARK: - A Link from Another Program

extension AddLink {
    /// What a link hands a Library window: its web address, or nil for a
    /// link that can't be used, and when it came.
    struct FilledIn {
        let address: URL?
        let arrival: Date
    }

    /// The link that a Library window was chosen for and has not opened yet.
    /// A later one replaces it: one sheet takes one address.
    @MainActor private static var waiting: FilledIn?

    /// How long a link waits for its window, in seconds: as long as an
    /// app-wide action waits for a Library window, so that a window opened
    /// much later never opens a sheet nobody asked it for.
    static let longestWait = PendingGlobalActions.lifetime

    /// Marks the `.addFromURL` notification that a link posted.
    static let isLinkKey = "addLinkWaits" // l10n: no (a key in a notification)

    /// The tag that begins the log line of a link that opened nothing,
    /// with why, and never with anything of the link.
    nonisolated static let ignoredLogTag = "ADD_LINK_IGNORED"

    /// Has the Library window `window`, which the router chose for the link,
    /// open Add from URL with `address` filled in, or with why not for nil:
    /// by the menu command's own notification, named for that window alone
    /// as a key pressed in it is (`WindowCommandRouting`). A window whose
    /// list is yet to come up takes the link as it appears.
    @MainActor
    static func fillIn(_ address: URL?, inLibraryWindow window: PlatformWindow?) {
        hold(address)
        var info: [AnyHashable: Any] = [isLinkKey: true]
        if let window { info["sourceWindow"] = window }
        NotificationCenter.default.post(name: .addFromURL, object: nil, userInfo: info)
    }

    /// Keeps a link's `address`, or nil for a link that can't be used, for
    /// the Library window that takes it (`takeWaiting(at:)`), from `date` on.
    @MainActor
    static func hold(_ address: URL?, at date: Date = Date()) {
        waiting = FilledIn(address: address, arrival: date)
    }

    /// The link that waits for a Library window, which no window takes
    /// twice, or nil when none does or it has waited too long at `date`.
    @MainActor
    static func takeWaiting(at date: Date = Date()) -> FilledIn? {
        defer { waiting = nil }
        guard let link = waiting, abs(date.timeIntervalSince(link.arrival)) <= longestWait else { return nil }
        return link
    }
}

/// Takes a web address dragged onto the Library (FR69): a link from a
/// browser, or an address from its address bar. A file's URL is refused, so
/// dragging a file here stays what it was.
struct WebAddressDrop: DropDelegate {
    /// Called on the main actor with the address dropped.
    let take: @MainActor (URL) -> Void

    /// Only items that are a URL and no file.
    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.url]) && !info.hasItemsConforming(to: [.fileURL])
    }

    /// Reads the first address dropped, and hands it on.
    func performDrop(info: DropInfo) -> Bool {
        Self.loadAddress(from: info.itemProviders(for: [.url]), then: take)
    }

    /// Reads the first of `providers` that holds a URL or text, and calls
    /// `take` on the main actor when it names a web address
    /// (`WebAddressKind.address(inPastedText:)`).
    /// - Returns: whether a provider was asked.
    @discardableResult
    static func loadAddress(
        from providers: [NSItemProvider], onFailure: @escaping @MainActor () -> Void = {},
        then take: @escaping @MainActor (URL) -> Void
    ) -> Bool {
        /// Hands `text` on when it names a web address.
        @Sendable func offer(_ text: String?) {
            let address = text.flatMap(WebAddressKind.address(inPastedText:))
            Task { @MainActor in
                if let address { take(address) } else { onFailure() }
            }
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in offer(url?.absoluteString) }
            return true
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: String.self) }) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in offer(text) }
            return true
        }
        offer(nil)
        return false
    }
}
