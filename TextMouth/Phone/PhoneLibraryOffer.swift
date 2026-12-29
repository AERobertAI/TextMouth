import Foundation
import TextMouthExport

/// Which commands a row of the iPhone's Library offers, in which order, under
/// which names (the iPhone interface spec, "A book's row" and "The Library's
/// top"). Each is one of the row's named VoiceOver actions, on the Actions
/// rotor, and the same command in its context menu for touch.
///
/// Every name is the Mac's: called from the shared wording where the Mac has
/// it there, and from `PhoneLibraryVocabulary` where it sits inline in a Mac
/// view. A plain type, so the Mac's test host can read what a row offers.
enum PhoneLibraryOffer {
    /// What a row's command does.
    enum Action: Hashable, Sendable {
        /// Opens the book's Book Settings.
        case bookInfo
        /// Enter Edit Mode checking this book alone.
        case select
        /// Say the count without moving from the book being checked.
        case selectionCount
        /// Puts the book at the end of the reading list.
        case addToReadingList
        /// Takes the book off the reading list; it stays in the library.
        case removeFromReadingList
        /// Asks for a folder, and moves the book there.
        case moveToFolder
        /// Downloads the book's files from the cloud now (FR43: a book not on this device yet).
        case downloadNow
        /// Removes the book's download from this iPhone while it stays in iCloud Drive (FR46).
        case removeDownload
        /// Keeps the book's files on every device that syncs (FR43, section 16).
        case keepOnAllDevices
        /// Ends keeping the book's files on every device that syncs.
        case stopKeepingOnAllDevices
        /// Opens the Export sheet for the book.
        case export
        /// Protect or change the password of this library copy.
        case setPassword
        /// Opens the audio editor on the book, an audiobook whose audio can be edited (FR53, phase E1).
        case editAudio
        /// Opens the book's text or its manifest in the editor (FR84): the Mac's Edit Text and Edit Manifest commands.
        case edit(PhoneBookEditCommand)
        /// Opens the Transcribe Audio sheet for the book, an audiobook with no transcript (DR27).
        case transcribe
        /// Opens the Transcribe Audio sheet for the book, an audiobook with a transcript, which transcribing replaces.
        case retranscribe
        /// Opens the Clean Up sheet for the book, an audiobook with a transcript (FR96).
        case cleanUpTranscript
        /// Asks whether to delete the book's transcript, then deletes it.
        case deleteTranscript
        /// Reloads the book from the web address it was added from (FR69).
        case reloadFromWeb
        /// Moves the book one place up the order the list shows.
        case moveUp
        /// Moves the book one place down the order the list shows.
        case moveDown
        /// Removes the book, asking first when the preference says so.
        case remove
        /// Opens Folder Settings or the feed's own settings for a feed folder.
        case folderSettings
        /// Renames the folder.
        case renameFolder
        /// Moves the folder into another.
        case moveFolder
        /// Opens the Export sheet for every book in the folder and below it, each into a folder of its own.
        case exportFolder
        /// Deletes the folder, asking what becomes of what it holds.
        case deleteFolder
        /// One of a feed's commands, offered by its row in the Feeds section (FR53): the Mac's `FeedCommand`.
        case feed(FeedCommand)
        /// One of a feed item's commands, offered by the row of an item not downloaded, and beside the book's own
        /// by the row of a downloaded one (FR53): the Mac's `FeedItemCommand`.
        case feedItem(FeedItemCommand)
        /// Says the row's information, briefly for Speak Info and in full for Speak Full Info (FR86), in the Mac's
        /// words (`PhoneSpeakInfo`): every row's last two commands.
        case spokenInfo(SummaryDetail)
        /// The same, picked from the row's context menu, which closes as it is
        /// picked: with VoiceOver on, the words wait out the return of its
        /// focus. Only the menu's buttons make it (`inMenu`); no row offers it.
        case spokenInfoFromMenu(SummaryDetail)

        /// In Edit Mode only the bar changes the Library. In particular
        /// Delete Folder and Delete Feed could erase unchecked books.
        var availableWhileEditing: Bool {
            switch self {
            case .bookInfo, .selectionCount, .spokenInfo, .spokenInfoFromMenu, .feedItem(.showDescription): true
            default: false
            }
        }

        /// This action as the context menu performs it: Speak Info's and
        /// Speak Full Info's become their menu form, any other is unchanged.
        var inMenu: Action {
            guard case .spokenInfo(let detail) = self else { return self }
            return .spokenInfoFromMenu(detail)
        }
    }

    /// One command a row offers: what it does, and its name.
    struct Command: Identifiable, Equatable, Sendable {
        /// What the command does.
        let action: Action
        /// Its name on the Actions rotor and in the context menu.
        let title: String
        /// Whether the command deletes something of the listener's, which the context menu marks as destructive: a
        /// book's removal, Delete Feed…, and a feed item's Delete Episode… (FR53).
        var isDestructive = false

        /// A row offers each action at most once, so the action identifies it.
        var id: Action { action }

        /// The command of `action`, a feed's command as the Mac offers it (FR53).
        init(_ action: FeedAction) {
            self.init(action: .feed(action.command), title: action.title, isDestructive: action.deletes)
        }

        /// The command of `action`, a feed item's command as the Mac offers it (FR53).
        init(_ action: FeedItemAction) {
            self.init(action: .feedItem(action.command), title: action.title, isDestructive: action.role == .destructive)
        }

        /// A command that does `action` under `title`; destructive when `isDestructive`.
        init(action: Action, title: String, isDestructive: Bool = false) {
            self.action = action
            self.title = title
            self.isDestructive = isDestructive || action == .remove || action == .deleteTranscript
        }
    }

    /// The row's action for `command`, one of the Mac's audio commands of a library row (`LibraryAudioCommand`).
    static func action(for command: LibraryAudioCommand) -> Action {
        switch command {
        case .editAudio: return .editAudio
        case .transcribe: return .transcribe
        case .retranscribe: return .retranscribe
        case .cleanUpTranscript: return .cleanUpTranscript
        case .deleteTranscript: return .deleteTranscript
        }
    }

    /// The Mac's audio command that `action` runs for `book`, or nil for an action that is none of them.
    static func audioCommand(for action: Action, book: Book) -> LibraryAudioCommand? {
        switch action {
        case .editAudio: return .editAudio(book)
        case .transcribe: return .transcribe([book])
        case .retranscribe: return .retranscribe(book)
        case .cleanUpTranscript: return .cleanUpTranscript(book)
        case .deleteTranscript: return .deleteTranscript(book)
        default: return nil
        }
    }

    /// Both the rotor and the context menu follow the current mode.
    @MainActor
    static func actions(on row: PhoneRowValue, editing: Bool, selectionCount: String? = nil) -> [Command] {
        let commands = row.offeredCommands
        if editing {
            let info = commands.filter { $0.action.availableWhileEditing }
            guard let selectionCount, row.kind == .book else { return info }
            return [Command(action: .selectionCount, title: selectionCount)] + info
        }
        guard row.kind == .book else { return commands }
        var ordinary = commands
        // After Book Settings, as on the Mac. Speak Info stays last.
        let position = ordinary.first?.action == .bookInfo ? 1 : 0
        ordinary.insert(Command(action: .select, title: LibrarySubviewWording.select), at: position)
        return ordinary
    }

    /// The commands of `book`'s row, each only where it applies, in the
    /// spec's order: Book Settings; Add to Reading List or Remove from Reading
    /// List; Move to Folder...; Export...; Edit Audio… for an audiobook whose
    /// audio can be edited; Move Up and Move Down, where the list shows an
    /// order the listener arranges; then the removal.
    ///
    /// - Parameters:
    ///   - book: The row's book.
    ///   - isInReadingList: Whether the book is in the reading list.
    ///   - moves: The book's moves through the order the list shows, or nil
    ///     where the list shows no order the listener arranges.
    ///   - removal: The removal preferences in force, which name the removal:
    ///     "Remove from Library..." when it asks first.
    ///   - isKeptOnAllDevices: Whether the book is kept on all devices, or nil
    ///     while sync is off, when neither keep command is offered (R1: nothing
    ///     is added before a folder is chosen).
    ///   - canDownload: Whether the book's files are only in the cloud, so Download Now is offered (FR43).
    ///   - canRemoveDownload: Whether the book is whole on this device in a synced library, so Remove Download is offered (FR46).
    ///   - editCommands: Edit Text… and Edit Manifest…, whichever the book is offered (`PhoneBookEditCommand.commands`, FR84).
    ///   - isTranscribed: Whether the book has a transcript (`TranscribedBooks`), which names Retranscribe Audio… in
    ///     place of Transcribe Audio… and offers Clean Up Transcript (Experimental)… and Delete Transcript… (DR27).
    ///   - feedActions: The commands of the feed item the book was downloaded from, which the Mac's row offers after
    ///     the cloud commands and in place of the removal, since Delete Download is the removal of a feed item (FR53).
    static func bookCommands(
        for book: Book,
        isInReadingList: Bool,
        moves: LibraryManualMoves?,
        removal: RemovalPreferences,
        isKeptOnAllDevices: Bool? = nil,
        canDownload: Bool = false,
        canRemoveDownload: Bool = false,
        editCommands: [PhoneBookEditCommand] = [],
        isTranscribed: Bool = false,
        feedActions: [FeedItemAction] = []
    ) -> [Command] {
        var commands = [Command(action: .bookInfo, title: PhoneLibraryVocabulary.bookSettings)]
        // The Mac's own rule: a book is offered exactly one of the two, by
        // whether the reading list holds it.
        let inList: Set<UUID> = isInReadingList ? [book.id] : []
        for listCommand in ReadingListCommand.commands(for: [book], isSelection: false, inList: inList) {
            let action: Action = listCommand.kind == .add ? .addToReadingList : .removeFromReadingList
            commands.append(Command(action: action, title: listCommand.title))
        }
        // Download Now for a book not on this device, as the Mac offers it.
        if canDownload {
            commands.append(Command(action: .downloadNow, title: LibraryCloudWording.downloadTitle(count: 1, forSelection: false)))
        }
        // Remove Download for a book whole on this device in a synced library, in the Mac's place after Download Now.
        if canRemoveDownload {
            commands.append(Command(action: .removeDownload, title: LibraryCloudWording.removeDownloadTitle(count: 1, forSelection: false)))
        }
        // One of the two keep commands, with sync on.
        if let isKept = isKeptOnAllDevices {
            commands.append(isKept
                ? Command(action: .stopKeepingOnAllDevices, title: SyncWording.stopKeepingTitle)
                : Command(action: .keepOnAllDevices, title: SyncWording.keepTitle))
        }
        // Nil for a feed's item, which stays in its feed's folder.
        if let moveTitle = LibraryTransitionWording.moveToFolderTitle(for: [book]) {
            commands.append(Command(action: .moveToFolder, title: moveTitle))
        }
        // The Mac's own command, in the Mac's place: after Move to Folder...
        // and before the moves and the removal (FR31).
        commands.append(Command(action: .export, title: BookExportWording.commandTitle(count: 1)))
        // Edit Text… and Edit Manifest…, in the Mac's place after Export…, each for a book the Mac offers its command for (FR84).
        commands += editCommands.map { Command(action: .edit($0), title: $0.title) }
        // The Mac's audio commands of a row, by the Mac's own rules and under its names, in the Mac's place after
        // Export…: Edit Audio… for an audiobook whose audio can be edited (FR53, phase E1), never a feed's episode;
        // then Transcribe Audio…, or, for a transcribed audiobook, Retranscribe Audio…, Clean Up Transcript
        // (Experimental)…, and Delete Transcript… (DR27). Nothing for a text book.
        commands += LibraryAudioCommand.commands(for: [book], isTranscribed: { _ in isTranscribed })
            .map { Command(action: action(for: $0), title: $0.title) }
        // A row can explain cloud-only files without opening a reader.
        if let request = BookPasswordRequest(book) {
            commands.append(Command(action: .setPassword, title: request.title))
        }
        // Reload from Web for a book added from a web address, by the Mac's own rule and under its name (FR69).
        if book.offersWebReload {
            commands.append(Command(action: .reloadFromWeb, title: ShortcutAction.reloadFromWeb.title))
        }
        for move in moves?.offered ?? [] {
            let action: Action = move.direction < 0 ? .moveUp : .moveDown
            commands.append(Command(action: action, title: move.title))
        }
        // The commands of the feed item the book came from, as the Mac's row offers them (FR53).
        commands += feedActions.map { Command($0) }
        // One feed item's own Delete Download stands for the removal, so a row never offers both (REV11 F2).
        if LibraryRemoveCommandWording.isOfferedOnRow(for: [book], feedActions: feedActions) {
            let removeTitle = removal.confirmsFirst || book.isFeedItem
                ? LibraryRemoveCommandWording(preferences: removal, books: [book]).menuTitle
                : RecentlyDeletedWording.remove
            commands.append(Command(action: .remove, title: removeTitle))
        }
        return commands
    }

    /// The folder's settings, then the file commands in the Mac's order: Rename Folder...,
    /// Move Folder..., Export 12 Books... where the folder holds books (FR31, phase 3), and Delete Folder... where the
    /// Mac offers it (`LibraryViewModel.offersDeleteFolder(_:)`). `bookCount` is the books in the folder and every
    /// folder below it, as the row says them, and names the Mac's own command ("Export…" for one book).
    static func folderCommands(offersDelete: Bool, bookCount: Int = 0, holdsFeed: Bool = false) -> [Command] {
        var commands = [
            Command(
                action: .folderSettings,
                title: holdsFeed ? LibraryFolderSettingsWording.feedButtonTitle : LibraryFolderSettingsWording.folderButtonTitle
            ),
            Command(action: .renameFolder, title: PhoneLibraryVocabulary.renameFolder),
            Command(action: .moveFolder, title: PhoneLibraryVocabulary.moveFolder),
        ]
        if bookCount > 0 {
            commands.append(Command(action: .exportFolder, title: BookExportWording.commandTitle(count: bookCount)))
        }
        if offersDelete {
            commands.append(Command(action: .deleteFolder, title: PhoneLibraryVocabulary.deleteFolder))
        }
        return commands
    }
}

// MARK: - The Library's One Alert

/// What the Library's alert shows (the iPhone): the question before a book is removed, or why Remove Download left a
/// book's download (FR46), as the Mac's alert says it. One alert modifier serves both, so the Library, the screen every
/// other screen is pushed over and which stays under the reader and its sheets, holds no more presentations than it
/// did before sync's commands came: a second alert there was the sync branch's one change to the screens under the
/// reader's Export sheet, whose kind switches lost their taps beside it.
enum PhoneLibraryAlert: Equatable {
    /// Asks whether to remove `book` from the library.
    case removal(Book, sharing: RemovalSharing? = nil)
    /// The counted question from Edit Mode, including any feed downloads.
    case selection(PhoneLibraryRemoval)
    /// Says why Remove Download left a book's download, in the words the command gave.
    case removeDownloadRefused(LibraryCloudRefusal)

    /// The alert's title.
    var title: String {
        switch self {
        case .selection(let request): return request.title
        case .removal(let book, _): return PhoneRowWording.removalTitle(for: book)
        case .removeDownloadRefused(let refusal): return refusal.title
        }
    }

    /// The alert's message. `syncIsOn` is whether sync is on as it is shown, which decides what the removal question
    /// says of the other devices (`PhoneRowWording.removalReach(syncIsOn:)`). A removal from `library` that stops or
    /// closes anything there says so last (`LibraryViewModel.deletionMessage(_:deleting:)`).
    @MainActor
    func message(syncIsOn: Bool, in library: LibraryViewModel) -> String {
        switch self {
        case .selection(let request):
            let sharing = request.sharing ?? library.removalSharing(request.books)
            return library.deletionMessage(
                request.message(sharing: sharing), deleting: request.books, sharing: sharing, syncIsOn: request.syncIsOn
            )
        case .removal(let book, let captured):
            let sharing = captured ?? library.removalSharing([book])
            let message = book.isFeedItem
                ? FeedDownloadRemovalWording(.deletePermanently, items: [book]).confirmationMessage
                : sharing.staying.contains(book.id)
                ? PhoneLibraryRemoval(books: [book], syncIsOn: syncIsOn, sharing: sharing).message
                : PhoneRowWording.removalMessage(syncIsOn: syncIsOn)
            return library.deletionMessage(message, deleting: [book], sharing: sharing, syncIsOn: syncIsOn)
        case .removeDownloadRefused(let refusal): return refusal.message
        }
    }
}
