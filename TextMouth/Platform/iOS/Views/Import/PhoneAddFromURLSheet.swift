import SwiftUI
import TextMouthBase

// MARK: - Add from URL… on the iPhone (FR67)

/// Opens the Add from URL sheet over the iPhone's one window (FR67), as
/// `PhoneFeedsHub` opens Add Feed: the Add to Library sheet's row asks for
/// it and closes, and the sheet opens in its place once that one has gone,
/// since a sheet opened while another is still closing is refused.
@MainActor
final class PhoneAddFromURLHub: BookImportSheetHub<AddFromURLModel> {
    /// The app's hub.
    static let shared = PhoneAddFromURLHub()

    /// Opens the sheet that was asked for, if one was, adding to `library`.
    func showRequested(in library: LibraryViewModel) {
        openRequested { [self] folder, adds in
            model = AddFromURLModel(library: library, folderPath: folder, addsToReadingList: adds)
        }
    }

    /// A paste or drop can finish after another address sheet opened.
    /// Never replace its contents or start a download on the listener's behalf.
    func offer(_ address: URL, in library: LibraryViewModel, at location: LibraryLocation) {
        guard model == nil else { return }
        let request = PhoneAddToLibraryRequest(location: location)
        model = AddFromURLModel(
            library: library, folderPath: request.folderPath,
            addsToReadingList: request.addsToReadingList, address: address
        )
    }

    /// A link that came while TextMouth was not on the screen, as at a launch
    /// for it, until it is (`offerWaitingLink(in:)`). A later one replaces it.
    private var waitingLink: URL?

    /// Takes `link` from another program (FR73): offered at once when the
    /// app is on the screen (`isActive`), where a sheet can open and what is
    /// in front can be told, and otherwise as soon as it is.
    func take(link: URL, in library: LibraryViewModel, isActive: Bool) {
        guard isActive else { return waitingLink = link }
        offer(link: link, in: library)
    }

    /// The app came to the screen: offers the link that waited for it.
    func offerWaitingLink(in library: LibraryViewModel) {
        guard let link = waitingLink else { return }
        waitingLink = nil
        offer(link: link, in: library)
    }

    /// A link from another program (FR73, `AddLink`): opens the sheet for
    /// the library's top folder with the link's web address filled in, or,
    /// for a link that can't be used, empty and saying why. Only Add fetches.
    ///
    /// It opens over the Library or a reader alone (`isRootInFront`): never
    /// in place of another address sheet, and never over any other sheet,
    /// which may hold unsaved text. A library that is shut takes no book.
    /// VoiceOver hears why nothing opened, once it has landed on what did
    /// come to the front.
    func offer(
        link: URL, in library: LibraryViewModel,
        isRootInFront: Bool = MagicTapWindow.current?.rootIsInFront != false
    ) {
        let isOpen = library.hasStartedLibrary
        guard isOpen, model == nil, isRootInFront else {
            DiagnosticLog.event(.import, "\(AddLink.ignoredLogTag): a sheet is open, or the library is shut")
            let why = isOpen ? ReaderViewWording.closeThisFirst : DataDirectoryUnavailableText.refusal(of: .addFromURL(nil))
            if let why { PhoneAnnouncer.say(why) }
            return
        }
        let address = AddLink.address(in: link)
        model = AddFromURLModel(
            library: library, folderPath: "", address: address, refusal: address == nil ? AddLink.refusal : nil
        )
    }

    /// Called only for an explicit Paste. Use the Mac's provider reader for
    /// links as well as text, without ever reading a test host's clipboard.
    static func clipboard() -> [NSItemProvider] {
        #if DEBUG
        if let text = PhoneLaunchRequest.webClipboard(ProcessInfo.processInfo.environment) {
            return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
        }
        #endif
        return UIPasteboard.general.itemProviders
    }
}

/// The Add from URL sheet on the iPhone (FR67), over the Mac's own
/// `AddFromURLModel` and in the Mac's words (`AddFromURLWording`).
///
/// VoiceOver's order: the heading "Add from URL", Cancel, the address
/// field, which takes focus and the keyboard as the sheet opens, its help
/// line, the warnings the address calls for, and Add. A failure and what
/// the sheet is doing are read where they appear and said once through the
/// model's own announcements, the warnings once typing pauses; what both
/// sheets do around their controls is `AddFromURLSheetBehaviour`'s.
struct PhoneAddFromURLSheet: View {
    /// The sheet's work.
    @ObservedObject var model: AddFromURLModel
    /// Called once the file is handed to the import, and on Cancel; the
    /// owner closes the sheet.
    let onClose: () -> Void

    /// Whether VoiceOver's focus is on the address field, where it lands.
    @AccessibilityFocusState private var isAddressFocused: Bool
    /// Whether the keyboard is in the address field.
    @FocusState private var addressHasKeyboard: Bool

    /// Escape and the scrub follow the sheet's button, including while work is under way.
    private func leave() {
        model.cancel()
        onClose()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(AddFromURLWording.addressLabel, text: $model.address)
                        .focused($addressHasKeyboard)
                        .openingControl($isAddressFocused)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { model.add() }
                        .disabled(model.isWorking)
                        .accessibilityLabel(AddFromURLWording.addressLabel)
                        .accessibilityHint(AddFromURLWording.addressHelp)
                    PhoneReadableCaption(AddFromURLWording.addressHelp)
                    ForEach(model.notes, id: \.self) { note in
                        PhoneReadableCaption(note)
                    }
                    PhoneActionButton(title: AddFromURLWording.addButton) {
                        model.add()
                    }
                    .disabled(!model.canAdd)
                }
                if model.failureMessage != nil || model.isWorking {
                    Section {
                        OperationFailureNotice(message: model.failureMessage)
                        if model.isWorking {
                            SheetWorkIndicator(label: AddFromURLWording.working)
                        }
                    }
                }
            }
            .voiceOverLands(on: $isAddressFocused)
            .navigationTitle(AddFromURLWording.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.cancel, action: leave)
            }
            // A fetch under way can't be swiped away: Cancel stops it.
            .interactiveDismissDisabled(model.isWorking)
            .modifier(AddFromURLSheetBehaviour(model: model, onAdded: onClose))
            .background(VoiceOverArrivalRunner { addressHasKeyboard = true }.accessibilityHidden(true))
        }
        .phoneSheetEscape(perform: leave)
    }
}

/// The Add from URL sheet over every iPhone screen (FR67), shown when the
/// hub holds its model.
struct PhoneAddFromURLPresentation: ViewModifier {
    /// What is presented.
    @ObservedObject private var hub = PhoneAddFromURLHub.shared

    func body(content: Content) -> some View {
        content.sheet(item: $hub.model) { shown in
            PhoneAddFromURLSheet(model: shown) { hub.model = nil }
        }
    }
}
