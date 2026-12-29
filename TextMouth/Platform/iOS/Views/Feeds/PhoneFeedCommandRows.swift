import SwiftUI
import UniformTypeIdentifiers

/// The file Export OPML… hands to the system's file exporter on the iPhone
/// (FR53, phase F4): the bytes of the subscriptions' OPML document
/// (`OPMLExport`), which the person saves where they choose.
struct OPMLExportDocument: FileDocument {
    /// The exporter reads nothing back: the document only writes.
    static var readableContentTypes: [UTType] { [OPMLFileType.written] }

    /// The file's bytes.
    let data: Data

    /// A document of `export`'s bytes.
    init(_ export: OPMLExport) {
        data = export.data
    }

    /// A document read from a file: its bytes as they are.
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    /// The file the exporter writes: the bytes as they are.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The commands on every feed, as the last rows of Settings' Feeds section on
/// the iPhone (FR53, phase F4): Refresh All Feeds Now, Import OPML…, and
/// Export OPML…, which the Mac has in its Library menu and its Feeds tab.
/// Every word is the Mac's, and so is what each does: the rows only ask the
/// Mac's own runner (`PhoneFeedsHub`, `LibraryFeedsPresenter`).
///
/// VoiceOver's order: the three buttons, each one element whose hint says
/// what it does. While a refresh runs, its button is dimmed and a line after
/// it says so.
/// - **Refresh All Feeds Now** says "Refreshing feeds…" and, once done, what
///   came, each once and after VoiceOver's own speech (`PhoneAnnouncer`).
/// - **Import OPML…** opens the system's file picker. Once a file is chosen,
///   the Import Subscriptions sheet opens over this screen; a file that can't
///   be read is an alert, which the root shows.
/// - **Export OPML…** opens the system's file exporter, and VoiceOver hears
///   how many subscriptions went into which file. With nothing to export, an
///   alert says so and no exporter opens.
///
/// The system returns VoiceOver's focus to a button once its picker closes.
/// A sheet doesn't (the spec, "Focus on arrival and return"), so the Import
/// sheet's closing asks for focus on Import OPML…. Each picker and the sheet
/// hangs on a row of its own: two file pickers on one view are reported not
/// to work.
struct PhoneFeedCommandRows: View {
    /// A row VoiceOver's focus is asked onto.
    private enum Row: Hashable, Sendable {
        /// Import OPML…, which the Import sheet returns to.
        case importOPML
    }

    /// The library whose feeds the commands work on.
    let library: LibraryViewModel
    /// What the commands show: the Import sheet's work, and what the two file pickers wait for.
    @ObservedObject private var presenter: LibraryFeedsPresenter
    /// The engine, observed so Refresh All Feeds Now is dimmed while there is no feed.
    @ObservedObject private var center: FeedCenter

    /// Whether Refresh All Feeds Now is refreshing.
    @State private var isRefreshing = false
    /// Where the Import sheet first offers to put the feeds' folders, kept from the request while its picker shows.
    @State private var importParentPath = ""
    /// The row can scroll away. Only leaving Settings retires an export.
    private let confirmations: SheetConfirmations
    @State private var export: (subscriptions: OPMLExport, canConfirm: @MainActor () -> Bool)?
    /// VoiceOver's focus, set only as the Import sheet closes.
    @AccessibilityFocusState private var focus: Row?

    /// The rows over `library`'s feeds, asking through the app's one feeds hub.
    init(library: LibraryViewModel, confirmingIn screen: SheetConfirmations) {
        self.library = library
        confirmations = screen
        _presenter = ObservedObject(wrappedValue: PhoneFeedsHub.shared.presenter)
        _center = ObservedObject(wrappedValue: library.feeds)
    }

    var body: some View {
        refreshRow
        if isRefreshing {
            SheetWorkIndicator(label: FeedSettingsWording.refreshing)
        }
        importRow
        exportRow
    }

    /// What the commands work with: the engine, the library, and no window.
    private var context: FeedCommandContext {
        PhoneFeedsHub.shared.context(in: library)
    }

    // MARK: - Refresh All Feeds Now

    /// Refresh All Feeds Now, in the Mac's words, dimmed while it runs and while the library has no feed.
    private var refreshRow: some View {
        PhoneActionButton(title: FeedSettingsWording.refreshAllNow, action: refreshAll)
            .disabled(isRefreshing || center.feeds.isEmpty)
            .accessibilityHint(FeedSettingsWording.refreshAllNowHint)
    }

    /// Refreshes every feed now, as the person asked, saying that it started and what came (`PhoneFeedsHub.refreshAll`).
    private func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let refresh = PhoneFeedsHub.shared.refreshAll(in: library)
        Task {
            await refresh.value
            isRefreshing = false
        }
    }

    // MARK: - Import OPML…

    /// Import OPML…: the system's file picker, then the Import Subscriptions sheet.
    private var importRow: some View {
        PhoneActionButton(title: FeedWording.importCommand) {
            #if DEBUG && targetEnvironment(simulator)
            // Replace just Files. The importer still reads the chosen file
            // and presents its subscriptions through the usual command.
            if let file = PhoneLaunchRequest.opmlFile(ProcessInfo.processInfo.environment) {
                presenter.opmlFileChosen(.success(file), in: context, parentPath: "")
                return
            }
            #endif
            presenter.chooseOPMLFile(in: context, parentPath: "")
        }
        .accessibilityHint(FeedWording.importPanelMessage)
        .accessibilityFocused($focus, equals: .importOPML)
        // The request leaves with its picker, so its folder is kept for the file that comes back.
        .onChange(of: presenter.opmlFileRequest) { _, request in
            if let request { importParentPath = request.parentPath }
        }
        .fileImporter(isPresented: isChoosingFile, allowedContentTypes: OPMLFileType.readable) { result in
            // Once the picker has closed: the sheet or the alert the file leads to would be refused while it is still going.
            let parentPath = importParentPath
            VoiceOverAnnouncer.afterSheetCloses {
                presenter.opmlFileChosen(result, in: context, parentPath: parentPath)
            }
        }
        .sheet(item: $presenter.opmlImport, onDismiss: {
            PhoneListFocus.focus(Row.importOPML, state: $focus)
        }, content: { model in
            PhoneOPMLImportSheet(model: model, library: library, feedFolders: LibraryFeedFolders.shared) {
                presenter.opmlImport = nil
            }
        })
    }

    /// Whether the file picker shows: while the presenter waits for a file. Closing it forgets the request.
    private var isChoosingFile: Binding<Bool> {
        Binding(
            get: { presenter.opmlFileRequest != nil },
            set: { isPresented in
                if !isPresented { presenter.opmlFileRequest = nil }
            }
        )
    }

    // MARK: - Export OPML…

    /// Export OPML…: the system's file exporter, or an alert saying there is nothing to export.
    private var exportRow: some View {
        PhoneActionButton(title: FeedWording.exportCommand) {
            presenter.chooseOPMLDestination(in: context)
        }
        .accessibilityHint(FeedWording.exportPanelMessage)
        // The request leaves with its exporter, so what it writes is kept for the words said once it is saved.
        .onChange(of: presenter.opmlExportRequest) { _, request in
            if let request { export = (request, confirmations.stillOpen) }
        }
        .fileExporter(
            isPresented: isExporting,
            // The request itself as the exporter opens, a turn before `export` holds it.
            document: (presenter.opmlExportRequest ?? export?.subscriptions).map { OPMLExportDocument($0) },
            contentType: OPMLFileType.written,
            defaultFilename: FeedWording.exportFileName,
            onCompletion: { result in
                guard let export else { return }
                // Once the exporter has closed, so its closing never cuts the words off, nor refuses a failure's alert.
                VoiceOverAnnouncer.afterSheetCloses {
                    presenter.opmlExportEnded(result, export.subscriptions, in: context, canConfirm: export.canConfirm)
                }
            }
        )
    }

    /// Whether the file exporter shows: while the presenter holds subscriptions to export. Closing it lets them go.
    private var isExporting: Binding<Bool> {
        Binding(
            get: { presenter.opmlExportRequest != nil },
            set: { isPresented in
                if !isPresented { presenter.opmlExportRequest = nil }
            }
        )
    }
}
