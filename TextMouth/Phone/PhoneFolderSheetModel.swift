import Combine
import Foundation

// MARK: - What a Sheet Acts On, and What It Did

/// The feed sheet stays under two sheets while a folder is made. Hold
/// the confirmation until both close and focus returns to its folder row.
@MainActor
final class PhoneFeedFolderReply {
    private let screen = SheetConfirmations()
    private var pending: String?

    /// Take the visit when opening New Folder, before the work starts.
    var keep: @MainActor (String) -> Void {
        { [weak self, current = screen.stillOpen] message in
            if current() { self?.pending = message }
        }
    }

    /// The picker closed. Cancel and a second dismissal have no reply.
    func pickerClosed() {
        guard let pending else { return }
        self.pending = nil
        screen.say(pending)
    }

    /// Leaving the feed sheet retires both a pending and a queued reply.
    func close() {
        pending = nil
        screen.close()
    }
}

/// A New Folder opened from a picker names that picker in its reply.
/// Use the current feed folders whenever the parent list is consulted.
enum PhoneFolderPicker {
    case move
    case addFeed(LibraryFeedFolders)
    case importOPML(LibraryFeedFolders)
    case feedDownloads(LibraryFeedFolders)

    /// The same name the listener heard on the row that opened the picker.
    var label: String {
        switch self {
        case .move: return PhoneFolderVocabulary.destinationFolder
        case .addFeed: return FeedWording.folderLabel
        case .importOPML: return FeedWording.importFolderLabel
        case .feedDownloads: return FeedWording.folderInfoLabel
        }
    }
}

/// Which of the iPhone's folder sheets is open, and what it acts on (the
/// iPhone interface spec, "Folder sheets").
enum PhoneFolderSheetTask {
    /// New Folder, making a folder inside the folder at `parentPath` ("" for
    /// the library's top level), as the Library shows it when New Folder is
    /// chosen.
    case newFolder(parentPath: String)
    /// Rename Folder, for this folder.
    case renameFolder(BookFolder)
    /// Move Folder, moving this folder under another parent.
    case moveFolder(BookFolder)
    /// Move to Folder, moving these books into another folder.
    case moveBooks([Book])
    /// Move to Library… (FR53, phase F4), moving a feed's downloaded episodes
    /// and articles into a library folder as books of the library's own, as
    /// the Mac's sheet does (`MoveToLibraryRequest`).
    case moveToLibrary(MoveToLibraryRequest)
    /// Make a folder and select it in the picker that asked for it.
    case newFolderInPicker(PhoneFolderPicker)
    /// Delete Folder, for a folder holding something: the Mac's question,
    /// with its Move Contents choice and its Delete Everything choice.
    case deleteFolder(BookFolder)
}

/// What a folder sheet did, handed to its presenter as it closes after a
/// success, so the Library can tell where focus goes. A sheet that closes
/// with nothing done, by Cancel or by VoiceOver's scrub, hands nothing over:
/// the presenter's `onDismiss` returns focus either way.
enum PhoneFolderSheetResult: Equatable {
    /// New Folder made the folder at `path`.
    case createdFolder(path: String)
    /// Rename Folder renamed the folder `id`, now at `path`.
    case renamedFolder(id: UUID, path: String)
    /// Move Folder moved the folder `id`, now at `path`.
    case movedFolder(id: UUID, path: String)
    /// Move to Folder moved the books `ids` into the folder at `path` ("" for
    /// the library's top level).
    case movedBooks(ids: [UUID], path: String)
    /// Delete Folder deleted the folder `id`, after moving its contents to
    /// `contentsMovedTo` ("" for the top level), or with everything in it when
    /// that is nil.
    case deletedFolder(id: UUID, contentsMovedTo: String?)
}

/// A folder sheet to present: its task, with an identity of its own, so the
/// Library presents every folder sheet through one `sheet(item:)`, and a
/// second request opens a sheet of its own rather than reusing the first.
struct PhoneFolderSheetRequest: Identifiable {
    /// Tells two requests apart.
    let id = UUID()
    /// Which sheet, and what it acts on.
    let task: PhoneFolderSheetTask
}

/// Where VoiceOver's focus lands as a folder sheet's form arrives: on what
/// the sheet is for (the spec, "Focus on arrival and return").
enum PhoneFolderSheetArrival: Hashable, Sendable {
    /// The name field, which also takes the keyboard.
    case nameField
    /// The row choosing the folder.
    case folderRow
}

/// Delete Folder...'s first step, which the Mac takes the same way.
enum PhoneFolderDeleteStart: Equatable {
    /// The folder held nothing, so it was removed at once, with no question.
    case removedAtOnce
    /// The folder holds something, so the Delete Folder sheet asks first.
    case asks
}

// MARK: - The Library Calls

/// The library calls the folder sheets make: by default the Mac's own
/// (`LibraryViewModel+FolderManagement`, `moveBooksReturningOutcome`), each of
/// which presents nothing and reports what happened, so a sheet can stay open
/// with the reason. Tests hand in their own, so no test touches a disk.
struct PhoneFolderOperations {
    /// Makes a folder named `name` in the folder at `parentPath`.
    var createFolder: @MainActor (_ name: String, _ parentPath: String) -> OperationOutcome
    /// Renames `folder` to `name`.
    var renameFolder: @MainActor (_ folder: BookFolder, _ name: String) async -> OperationOutcome
    /// Moves `folder` under the folder at `parentPath`.
    var moveFolder: @MainActor (_ folder: BookFolder, _ parentPath: String) async -> OperationOutcome
    /// Moves `books` into the folder at `path`.
    var moveBooks: @MainActor (_ books: [Book], _ path: String) async -> OperationOutcome
    /// Moves what `request` names, a feed's downloads, into the library
    /// folder at `path`; a success carries what the move did, to say once
    /// the sheet has closed (`MoveToLibraryRequest.move(toFolder:in:)`).
    var moveToLibrary: @MainActor (_ request: MoveToLibraryRequest, _ path: String) async -> OperationOutcome
    /// Moves `folder`'s contents to the folder at `path`, then deletes it.
    var removeFolderMovingContents: @MainActor (_ folder: BookFolder, _ path: String) async -> OperationOutcome
    /// Deletes `folder` and everything in it. The library's own error alert
    /// names whatever couldn't be deleted, as on the Mac.
    var removeFolderAndEverything: @MainActor (_ folder: BookFolder) async -> Void

    /// The Mac's own calls on `library`, with the books counted when Delete Folder opened.
    @MainActor
    static func calling(
        _ library: LibraryViewModel, announceMove: Bool = true, deletion: LibraryViewModel.FolderDeletion? = nil
    ) -> PhoneFolderOperations {
        PhoneFolderOperations(
            createFolder: { library.createFolderReturningOutcome(name: $0, parentPath: $1) },
            renameFolder: { await library.renameFolderReturningOutcome($0, to: $1) },
            moveFolder: { await library.moveFolderReturningOutcome($0, toParent: $1) },
            moveBooks: { await library.moveBooksReturningOutcome($0, toFolder: $1, announceCompletion: announceMove) },
            moveToLibrary: { await $0.move(toFolder: $1, in: library) },
            removeFolderMovingContents: { await library.removeFolderMovingContentsReturningOutcome($0, toPath: $1) },
            removeFolderAndEverything: { folder in
                let request = deletion ?? library.folderDeletion(folder)
                guard let checked = library.checkedFolderDeletion(request),
                      await library.readyForRemoval(checked.books) else { return }
                library.removeFolderAndEverything(folder, confirmed: checked)
            }
        )
    }
}

// MARK: - The Model

/// Everything a folder sheet on the iPhone decides, so that its SwiftUI view
/// only shows it and calls it, and the Mac's test host can test it: the
/// sheet's words, what is typed and chosen, whether the confirm button is
/// enabled, the folders offered, the work under way, a failure's reason, and
/// the sentence said once the sheet has closed.
///
/// Each rule is the Mac's own sheet's (`Views/Library/LibrarySheetViews.swift`),
/// over the same library calls: a failure keeps the sheet open with what was
/// typed and chosen, shows the reason, and says it once; a change to what was
/// typed or chosen clears it.
@MainActor
final class PhoneFolderSheetModel: ObservableObject {
    /// Which sheet this is, and what it acts on.
    let task: PhoneFolderSheetTask

    /// The name typed: New Folder's new name, or Rename Folder's, which starts
    /// as the folder's own. Changing it clears a failure about the last one.
    @Published var name: String {
        didSet {
            if name != oldValue { failureMessage = nil }
        }
    }

    /// The path of the folder chosen ("" for the library's top level): New
    /// Folder's parent, Move Folder's new parent, Move to Folder's
    /// destination, or where Delete Folder moves the contents. Changing it
    /// clears a failure about the last one.
    @Published var destination: String {
        didSet {
            destinationID = destinationFolders.first { $0.fullPath == destination }?.id
            failureMessage = nil
        }
    }

    /// Keep the identity of a move destination even if sync reuses the path.
    private var destinationID: UUID?

    /// The folder picker captures this value alongside the paths it offers.
    var destinationFolders: [BookFolder] { library.library.folders }

    /// Preserve the identity at presentation, even if the picker stayed
    /// open across a change. Choosing the same path afresh permits a retry.
    func chooseDestination(_ path: String, offeredIn folders: [BookFolder]) {
        destination = path
        destinationID = folders.first { $0.fullPath == path }?.id
    }

    /// Why the last attempt failed, shown until what it was about changes.
    @Published private(set) var failureMessage: String?
    /// Whether the sheet's work is under way: its buttons are dimmed and it
    /// can't be closed meanwhile, so the work can't start twice or be left
    /// halfway.
    @Published private(set) var isWorking = false

    /// The library the sheet edits, read for its folders and counts.
    private let library: LibraryViewModel
    /// Delete Everything can reach the other devices as soon as this library accepts removal receipts.
    var maySendRemovals: Bool { SyncCenter.shared.maySendRemovals(from: library) }
    /// The calls that make the edits.
    private let operations: PhoneFolderOperations
    /// Keep the count and the books it names together until Delete Folder closes.
    private let deletion: LibraryViewModel.FolderDeletion?
    /// Says a failure, once, as it happens, and what the sheet is doing when that takes a while.
    private let announce: @MainActor (String) -> Void
    /// Says what the sheet did, once it has closed.
    private let announceAfterClosing: @MainActor (String) -> Void
    /// Takes what this sheet's own work did, for an owner that says it from
    /// the sheet's closing itself; nil says it through `announceAfterClosing`.
    private let ownerSaysAfterClosing: (@MainActor (String) -> Void)?

    /// A model for `task` over `library`. The calls, and the two ways of
    /// speaking, are the app's own unless a test hands in others: a failure
    /// is said a moment after the button that caused it, so SwiftUI's own
    /// layout notification can't cut it off (`PhoneAnnouncer.say`), and the
    /// sentence after is said once the sheet has closed, as the Mac's Library
    /// window says it (`VoiceOverAnnouncer.announceAfterSheetCloses`).
    ///
    /// `ownerSaysAfterClosing` is for a sheet whose owner also sends
    /// VoiceOver's focus as it closes (Move to Library…, FR53 phase F4): the
    /// owner is handed the sentence and says it after the focus has moved,
    /// since words posted a fixed moment after the button would be cut off by
    /// the row VoiceOver then reads. It takes this sheet's own sentence only:
    /// New Folder...'s, opened from this sheet, is still said as that sheet
    /// closes.
    init(
        task: PhoneFolderSheetTask,
        library: LibraryViewModel,
        operations: PhoneFolderOperations? = nil,
        announce: (@MainActor (String) -> Void)? = nil,
        announceAfterClosing: (@MainActor (String) -> Void)? = nil,
        ownerSaysAfterClosing: (@MainActor (String) -> Void)? = nil
    ) {
        self.task = task
        self.library = library
        let deletion: LibraryViewModel.FolderDeletion?
        if case .deleteFolder(let folder) = task {
            deletion = library.folderDeletion(folder)
        } else {
            deletion = nil
        }
        self.deletion = deletion
        self.operations = operations ?? .calling(library, deletion: deletion)
        self.announce = announce ?? { PhoneAnnouncer.say($0) }
        self.announceAfterClosing = announceAfterClosing ?? { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) }
        self.ownerSaysAfterClosing = ownerSaysAfterClosing
        _name = Published(initialValue: Self.initialName(for: task))
        let initial = Self.initialDestination(for: task, in: library)
        _destination = Published(initialValue: initial)
        destinationID = library.library.folders.first { $0.fullPath == initial }?.id
    }

    // MARK: Words

    /// The sheet's title, read as its heading: the Mac's sheet's heading.
    var title: String {
        switch task {
        case .newFolder, .newFolderInPicker: return PhoneFolderVocabulary.newFolderTitle
        case .renameFolder: return PhoneFolderVocabulary.renameFolderTitle
        case .moveFolder(let folder): return PhoneFolderVocabulary.moveFolderTitle(folderName: folder.name)
        case .moveBooks(let books): return PhoneFolderVocabulary.moveBooksTitle(titles: books.filter { !$0.isFeedItem }.map(\.title))
        case .moveToLibrary(let request): return request.heading
        case .deleteFolder: return PhoneFolderVocabulary.deleteFolderTitle
        }
    }

    /// The button that does the sheet's work: Create, Rename, Move, or, on
    /// Delete Folder's Move Contents screen, Move Contents & Delete Folder.
    var confirmTitle: String {
        switch task {
        case .newFolder, .newFolderInPicker: return PhoneFolderVocabulary.create
        case .renameFolder: return CommonWording.rename
        case .moveFolder, .moveBooks, .moveToLibrary: return PhoneFolderVocabulary.move
        case .deleteFolder: return PhoneFolderVocabulary.moveContentsAndDelete
        }
    }

    /// What the sheet says while its work is under way, as the Mac's work
    /// indicator does. New Folder's work ends at once, so it has none.
    var workLabel: String? {
        switch task {
        case .newFolder, .newFolderInPicker: return nil
        case .renameFolder: return PhoneFolderVocabulary.renamingFolder
        case .moveFolder: return PhoneFolderVocabulary.movingFolder
        case .moveBooks(let books): return PhoneFolderVocabulary.movingBooks(count: books.filter { !$0.isFeedItem }.count)
        case .moveToLibrary(let request): return PhoneFolderVocabulary.movingBooks(count: request.books.count)
        case .deleteFolder: return PhoneFolderVocabulary.movingContents
        }
    }

    /// The name field's spoken label, as the Mac's: "Folder name" in New
    /// Folder and "New folder name" in Rename Folder; nil for a sheet with no
    /// name field. Its placeholder is "Folder name" in both, as on the Mac.
    var nameLabel: String? {
        switch task {
        case .newFolder: return PhoneFolderVocabulary.folderName
        case .renameFolder, .newFolderInPicker: return PhoneFolderVocabulary.newFolderName
        case .moveFolder, .moveBooks, .moveToLibrary, .deleteFolder: return nil
        }
    }

    /// What the sheet is for, read first in its form, where the Mac's sheet
    /// says it under its heading: Move to Library…'s "Moves this episode into
    /// a library folder as a book you can edit; it leaves the feed"; nil for
    /// the other sheets, whose titles say it.
    var explanation: String? {
        if case .moveToLibrary(let request) = task { return request.hint }
        return nil
    }

    /// Where VoiceOver's focus lands as the form arrives: the name field
    /// where there is one, and otherwise the row choosing the folder.
    var arrival: PhoneFolderSheetArrival {
        nameLabel == nil ? .folderRow : .nameField
    }

    /// Whether the name is selected as the field takes the keyboard, so that
    /// typing replaces it, as a Mac text field selects its text when it takes
    /// the keyboard: Rename Folder's, which starts as the folder's name. New
    /// Folder's starts empty.
    var selectsNameOnArrival: Bool {
        if case .renameFolder = task { return true }
        return false
    }

    /// The folder row's visible caption, as the Mac's pop-up's title, or nil
    /// for Rename Folder, which chooses no folder.
    var destinationCaption: String? {
        switch task {
        case .newFolder, .newFolderInPicker: return PhoneFolderVocabulary.parentFolder
        case .renameFolder: return nil
        case .moveFolder: return PhoneFolderVocabulary.newParentFolder
        case .moveBooks, .moveToLibrary: return PhoneFolderVocabulary.destination
        case .deleteFolder: return PhoneFolderVocabulary.moveContentsTo
        }
    }

    /// The folder row's spoken label, as the Mac's pop-up's, which also titles
    /// the list of folders it opens; nil for Rename Folder.
    var destinationLabel: String? {
        switch task {
        case .newFolder: return PhoneFolderVocabulary.parentFolder
        case .newFolderInPicker: return PhoneFolderVocabulary.parentFolderForNewFolder
        case .renameFolder: return nil
        case .moveFolder: return PhoneFolderVocabulary.destinationParentFolder
        case .moveBooks, .moveToLibrary: return PhoneFolderVocabulary.destinationFolder
        case .deleteFolder: return PhoneFolderVocabulary.destinationForContents
        }
    }

    /// The button that closes the sheet with nothing done: the Mac's "Cancel",
    /// or, in Move to Folder's New Folder..., the Mac's "Cancel New Folder",
    /// named apart from the Move sheet's own Cancel.
    var cancelTitle: String {
        if case .newFolderInPicker = task { return LibraryFolderPicker.cancelNewFolderTitle }
        return CommonWording.cancel
    }

    /// What that button does, where the Mac says it: Cancel New Folder's
    /// "Closes the new folder's fields and keeps the folder chosen."; nil for
    /// a plain Cancel.
    var cancelHint: String? {
        if case .newFolderInPicker = task { return LibraryFolderPicker.cancelNewFolderHint }
        return nil
    }

    /// Whether the sheet offers New Folder..., making a folder to move the
    /// books into, as the Mac's Move to Folder and Move to Library… do below
    /// their folders.
    var offersNewFolder: Bool {
        switch task {
        case .moveBooks, .moveToLibrary: return true
        case .newFolder, .renameFolder, .moveFolder, .newFolderInPicker, .deleteFolder: return false
        }
    }

    /// The model of Move to Folder's New Folder..., over the same library,
    /// calls, and speech: its folder, once made, becomes the destination
    /// (`PhoneFolderSheetResult.createdFolder`), and it says the Mac's
    /// "Folder Q3 created. Destination folder: Reports/Q3." once it has
    /// closed.
    func newFolderModel(confirmingIn screen: SheetConfirmations? = nil) -> PhoneFolderSheetModel {
        PhoneFolderSheetModel(
            task: .newFolderInPicker(.move),
            library: library,
            operations: operations,
            announce: announce,
            announceAfterClosing: screen?.say ?? announceAfterClosing
        )
    }

    /// The words of Delete Folder's question and of Delete Everything, as the
    /// Mac builds them for the folder (`LibraryView.deleteEverythingWording`),
    /// with the phone's retention period. Nil for the other sheets.
    var deleteWording: FolderRemovalWording? {
        guard case .deleteFolder(let folder) = task, let deletion else { return nil }
        return FolderRemovalWording(
            mode: deletion.mode,
            folderName: folder.name,
            bookCount: deletion.books.count,
            feedTitles: library.feedTitles(inside: folder),
            ownFeedTitles: library.feedTitles(of: folder),
            keptBookCount: library.keptBookCount(inFolderTree: folder.fullPath),
            retention: deletion.retention ?? RecentlyDeletedBooks.retention
        )
    }

    /// What Delete Everything's own question says: the Mac's words, and that
    /// a book of the folder stops playing, when one does (B192). Empty for
    /// the other sheets.
    func deleteQuestion(syncIsOn: Bool) -> String {
        guard let wording = deleteWording, let deletion else { return "" }
        return library.deletionMessage(
            wording.confirmationMessage(syncIsOn: (syncIsOn || deletion.syncIsOn) && deletion.sharing.local.isEmpty),
            deleting: deletion.books, sharing: deletion.sharing, syncIsOn: syncIsOn || deletion.syncIsOn, folderName: wording.folderName
        )
    }

    /// The Move Contents screen's title, naming the folder; nil for the
    /// other sheets.
    var moveContentsTitle: String? {
        guard case .deleteFolder(let folder) = task else { return nil }
        return PhoneFolderVocabulary.moveContentsTitle(folderName: folder.name)
    }

    /// What the Move Contents screen is for, naming the folder; nil for the
    /// other sheets.
    var moveContentsExplanation: String? {
        guard case .deleteFolder(let folder) = task else { return nil }
        return PhoneFolderVocabulary.moveContentsExplanation(folderName: folder.name)
    }

    // MARK: Folders Offered

    /// The folders the sheet's folder row offers, "Library Root" first, in the
    /// library's tree order, by the Mac's sheet's rules:
    /// - New Folder: a folder a new one may go in, one above the deepest level.
    /// - Move Folder: outside the tree, with room for every level moving.
    /// - Move to Folder, and Move to Library…: every folder.
    /// - Delete Folder: outside the tree, with room for the subfolders.
    /// - Rename Folder: none.
    var destinationOptions: [LibraryFolderOption] {
        let folders = library.library
        switch task {
        case .newFolder, .newFolderInPicker(.move):
            return LibraryFolderOption.options(in: folders) { $0.depth < BookFolder.maxDepth }
        case .newFolderInPicker(.addFeed(let feeds)), .newFolderInPicker(.importOPML(let feeds)):
            // A new subscription will make a folder of its own inside this one.
            return AddFeedPlaces.newFolderParents(in: folders, feedFolders: feeds)
        case .newFolderInPicker(.feedDownloads(let feeds)):
            return AddFeedPlaces.parents(in: folders, feedFolders: feeds)
        case .renameFolder:
            return []
        case .moveFolder(let folder):
            return LibraryFolderOption.destinations(in: folders, moving: currentPath(of: folder), contentsOnly: false)
        case .moveBooks, .moveToLibrary:
            return LibraryFolderOption.options(in: folders)
        case .deleteFolder(let folder):
            return LibraryFolderOption.destinations(in: folders, moving: currentPath(of: folder), contentsOnly: true)
        }
    }

    /// The folders offered, as the choices of `PhoneChoiceSheet` (the spec,
    /// "Choices"): each by its path, labelled as the Mac's pop-up labels it.
    var destinationChoices: [PhoneChoice<String>] {
        destinationOptions.map { PhoneChoice(id: $0.path, label: $0.label) }
    }

    /// The words the folder row shows and speaks as its value: the chosen
    /// folder's label in the list, "Library Root" for the top level, or the
    /// path itself for one the list doesn't offer.
    var destinationValue: String {
        if let option = destinationOptions.first(where: { $0.path == destination }) {
            return option.label
        }
        return destination.isEmpty ? LibraryFolderOption.rootLabel : destination
    }

    // MARK: Decisions

    /// Whether the confirm button is enabled, by the Mac's sheet's rule, and
    /// never while the work is under way:
    /// - New Folder: a name that can be a folder's.
    /// - Rename Folder: such a name, other than the folder's own.
    /// - Move Folder: a parent other than the folder's own.
    /// - Move to Folder, Move to Library…, and Delete Folder's Move Contents:
    ///   always.
    var canConfirm: Bool {
        guard !isWorking else { return false }
        switch task {
        case .newFolder, .newFolderInPicker:
            return BookFolder.normalizedName(name) != nil
        case .renameFolder(let folder):
            return BookFolder.canRename(to: name, from: folder.name)
        case .moveFolder(let folder):
            return destination != folder.parentPath
        case .moveBooks, .moveToLibrary, .deleteFolder:
            return true
        }
    }

    /// Delete Folder...'s first step, as the Mac takes it: a folder holding
    /// nothing is removed at once, by the library's own call, whose failure
    /// the library's alert explains, and a folder holding anything presents
    /// the Delete Folder sheet. `remove` stands in for the library's call in
    /// a test.
    static func startDeleting(
        _ folder: BookFolder,
        in library: LibraryViewModel,
        removingEmptyWith remove: (@MainActor (BookFolder) -> Void)? = nil
    ) -> PhoneFolderDeleteStart {
        guard library.folderHasContents(folder) else {
            if let remove {
                remove(folder)
            } else {
                library.removeFolder(folder)
            }
            return .removedAtOnce
        }
        return .asks
    }

    // MARK: Doing the Work

    /// Does the sheet's work, once: makes, renames, or moves the folder,
    /// moves the books, or moves Delete Folder's contents out and deletes it.
    ///
    /// After a success it schedules the sentence said once the sheet has
    /// closed, if there is one, and returns what was done, for the sheet to
    /// close with. After a failure it keeps the reason, says it once, and
    /// returns nil, so the sheet stays open with what was typed and chosen.
    /// It does nothing, returning nil, while the confirm button is dimmed.
    func confirm() async -> PhoneFolderSheetResult? {
        guard canConfirm else { return nil }
        // The last failure was about the attempt before.
        failureMessage = nil
        guard destinationIsCurrent else {
            fail(MoveToLibraryError.folderMissing.localizedDescription)
            return nil
        }
        // Sync can give this parent to a feed while the sheet is open,
        // without moving it or changing its identity.
        if case .newFolderInPicker = task, !destinationOptions.contains(where: { $0.path == destination }) {
            fail(FolderOperationConflict.invalidPath(destination).message)
            return nil
        }
        isWorking = true
        let notice = OperationFailureNotice.noticeOfWork(saying: workLabel, announce: announce)
        let (outcome, result) = await perform()
        notice?.cancel()
        isWorking = false
        if let failure = outcome.failureMessage {
            fail(failure)
            return nil
        }
        if let sentence = sentenceAfter(outcome) {
            // The owner's, when it says the sentence from the sheet's closing itself.
            (ownerSaysAfterClosing ?? announceAfterClosing)(sentence)
        }
        return result
    }

    /// Delete Folder's Delete Everything, once its confirmation is answered:
    /// deletes the folder and everything in it. Returns what was done when the
    /// folder is gone, and nil when it isn't, as when a file couldn't be
    /// deleted and the library's alert says so; the sheet closes either way,
    /// as the Mac's question does. Nothing for the other sheets.
    func deleteEverything() async -> PhoneFolderSheetResult? {
        guard case .deleteFolder(let folder) = task, !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        await operations.removeFolderAndEverything(folder)
        let isGone = !library.library.folders.contains { $0.id == folder.id }
        return isGone ? .deletedFolder(id: folder.id, contentsMovedTo: nil) : nil
    }

    /// Keeps the reason an attempt failed, for the sheet to show, and says it
    /// once.
    private func fail(_ reason: String) {
        failureMessage = reason
        announce(reason)
    }

    /// Every choice of a folder reaches the library as a path. If sync took
    /// the folder away or put another in its place, ask for a fresh choice
    /// before passing that path: a folder made or moved where no folder is
    /// now would be in no list, with all its books.
    private var destinationIsCurrent: Bool {
        destination.isEmpty || destinationFolders.contains {
            $0.id == destinationID && $0.fullPath == destination
        }
    }

    /// Makes the library call for the sheet, and what it did should it work.
    private func perform() async -> (OperationOutcome, PhoneFolderSheetResult) {
        switch task {
        case .newFolder, .newFolderInPicker:
            let made = BookFolder.normalizedName(name) ?? name
            return (operations.createFolder(name, destination), .createdFolder(path: createdPath(named: made)))
        case .renameFolder(let folder):
            let outcome = await operations.renameFolder(folder, name)
            return (outcome, .renamedFolder(id: folder.id, path: currentPath(of: folder)))
        case .moveFolder(let folder):
            let outcome = await operations.moveFolder(folder, destination)
            return (outcome, .movedFolder(id: folder.id, path: currentPath(of: folder)))
        case .moveBooks(let books):
            // A feed download stays put.
            let moved = books.filter { !$0.isFeedItem }.map(\.id)
            return (await operations.moveBooks(books, destination), .movedBooks(ids: moved, path: destination))
        case .moveToLibrary(let request):
            // The books keep their identities as they become the library's own.
            return (await operations.moveToLibrary(request, destination), .movedBooks(ids: request.books.map(\.id), path: destination))
        case .deleteFolder(let folder):
            let outcome = await operations.removeFolderMovingContents(folder, destination)
            return (outcome, .deletedFolder(id: folder.id, contentsMovedTo: destination))
        }
    }

    /// The sentence said once the sheet has closed after `outcome`, as the
    /// Mac says it: New Folder's "Folder Q3 created in Reports.", Move to
    /// Folder's New Folder...'s "Folder Q3 created. Destination folder:
    /// Reports/Q3.", what Move to Folder left where it was, if anything, and
    /// what Move to Library… did ("Moved “Ep. 368” into Podcasts/Keepers. …").
    /// The other sheets say nothing on the Mac, where the list shows the
    /// change.
    private func sentenceAfter(_ outcome: OperationOutcome) -> String? {
        switch task {
        case .newFolder:
            guard let made = BookFolder.normalizedName(name) else { return nil }
            return NewFolderSheet.createdAnnouncement(name: made, parentPath: destination)
        case .newFolderInPicker(let picker):
            guard let made = BookFolder.normalizedName(name) else { return nil }
            return LibraryFolderPicker.newFolderCreatedAnnouncement(
                name: made,
                pickerLabel: picker.label,
                chosen: createdPath(named: made)
            )
        case .moveBooks, .moveToLibrary:
            return outcome.message
        case .renameFolder, .moveFolder, .deleteFolder:
            return nil
        }
    }

    // MARK: Helpers

    /// The path of the folder New Folder makes, named `made` as the library
    /// stores the name, in the folder chosen: worked out as the Mac's folder
    /// picker works it out.
    private func createdPath(named made: String) -> String {
        destination.isEmpty ? made : "\(destination)/\(made)"
    }

    /// The path the library gives `folder` now, which an edit may have
    /// changed since the sheet opened; the sheet's copy's when it's gone.
    private func currentPath(of folder: BookFolder) -> String {
        library.library.folders.first { $0.id == folder.id }?.fullPath ?? folder.fullPath
    }

    /// The name a sheet starts with: Rename Folder's folder's own, so a small
    /// change needs no retyping, as on the Mac; nothing for the others.
    private static func initialName(for task: PhoneFolderSheetTask) -> String {
        if case .renameFolder(let folder) = task { return folder.name }
        return ""
    }

    /// The folder a sheet starts with chosen, as the Mac's sheets choose it:
    /// - New Folder: the folder the Library shows.
    /// - Move Folder, and Delete Folder's Move Contents: the folder's parent.
    /// - Move to Folder, and Move to Library…: the folder books were last moved
    ///   to, while it's still in the library, or else the top level.
    private static func initialDestination(for task: PhoneFolderSheetTask, in library: LibraryViewModel) -> String {
        switch task {
        case .newFolder(let parentPath):
            return parentPath
        case .renameFolder, .newFolderInPicker:
            return ""
        case .moveFolder(let folder), .deleteFolder(let folder):
            return folder.parentPath
        case .moveBooks, .moveToLibrary:
            let last = library.lastMovedFolderPath
            let offered = LibraryFolderOption.options(in: library.library).contains { $0.path == last }
            return offered ? last : ""
        }
    }

}
