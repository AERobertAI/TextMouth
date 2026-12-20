import SwiftUI

/// What the feed reader presents over every iPhone screen (FR53, phases F1
/// and F4): the Add Feed sheet, Feed Info, an item's description, Move to
/// Library…, the question asked before a command that can't be undone, and
/// the notice after a command.
/// The Mac's Library window shows the same on itself
/// (`LibraryFeedsWindowSupport`); the phone has one window, so the root shows
/// them for every Library screen stacked in it, and the Library's rows only
/// hand their commands to the hub (`PhoneFeedsHub`).
///
/// Each sheet and alert is a modifier of its own, so the type checker takes
/// the chain (the Mac's window support was split for the same reason).
struct PhoneFeedPresentations: ViewModifier {
    /// The app's model, whose library the feeds' commands work on.
    let model: PhoneAppModel
    /// What is presented, shared with every screen's rows.
    @ObservedObject private var presenter: LibraryFeedsPresenter

    /// The presentations over `model`.
    init(model: PhoneAppModel) {
        self.model = model
        presenter = PhoneFeedsHub.shared.presenter
    }

    func body(content: Content) -> some View {
        withAlerts(withSheets(content))
            .onAppear {
                // Says how a download the listener asked for ends, as `PhoneFeedAnnouncements` words it.
                PhoneFeedsHub.shared.listen(to: library.feeds)
            }
    }

    /// The library the commands run in.
    private var library: LibraryViewModel { model.library }

    /// What a command chosen in a sheet works with.
    private var context: FeedCommandContext {
        PhoneFeedsHub.shared.context(in: library)
    }

    // MARK: - Sheets

    /// Add Feed, Feed Info, and Show Description…, each over the Mac's model and in a phone sheet.
    private func withSheets(_ view: some View) -> some View {
        view
            .sheet(item: $presenter.addFeed, onDismiss: {
                presenter.addFeedDidClose(in: nil, center: library.feeds)
            }, content: { addFeed in
                PhoneAddFeedSheet(
                    model: addFeed,
                    library: library.library,
                    feedFolders: LibraryFeedFolders.shared,
                    onSubscribed: { feed in presenter.addFeedSubscribed(feed) },
                    onCancel: { presenter.cancelAddFeed() }
                )
            })
            // Once Feed Info has gone, however it was closed, the hub tells the Library screen that opened it, which sends
            // VoiceOver's focus back to what did.
            .sheet(item: $presenter.feedInfo, onDismiss: {
                PhoneFeedsHub.shared.feedInfoClosings.send()
            }, content: { info in
                PhoneFeedInfoSheet(
                    model: info,
                    feedFolders: LibraryFeedFolders.shared,
                    requestUnsubscribe: { presenter.requestUnsubscribe(info.feedID, in: context) },
                    // Confirmed in Feed Info's own alert: deletes only what that question named.
                    onUnsubscribe: { confirmation in presenter.confirm(confirmation, in: context) },
                    onResubscribe: { presenter.resubscribe(info.feedID, in: context) },
                    deleteFeedConfirmation: { presenter.deleteFeedConfirmation(for: info.feedID, in: context) },
                    onDeleteFeed: { presenter.deleteFeed(info.feedID, in: context) },
                    onDone: { presenter.feedInfo = nil }
                )
            })
            .sheet(item: $presenter.itemDescription) { description in
                PhoneFeedItemDescriptionSheet(description: description) {
                    presenter.itemDescription = nil
                }
            }
            // Move to Library… (FR53, phase F4): the phone's folder sheet over the Mac's request. The feed's folder then
            // lists the item "In Library", and focus follows it there: only once the sheet has gone (`onDismiss`), since
            // focus can't be sent to a row a sheet still covers. The hub tells the Library screen whose row asked, with
            // whether anything moved, and then says what the move did, after VoiceOver has read the row it landed on.
            .sheet(item: $presenter.moveToLibrary, onDismiss: {
                PhoneFeedsHub.shared.moveToLibrarySheetClosed()
            }, content: { request in
                PhoneFolderSheet(library: library, movingToLibrary: request) { sentence in
                    PhoneFeedsHub.shared.moveToLibrarySheetMoved(saying: sentence)
                } onFinish: { _ in }
            })
    }

    // MARK: - Alerts

    /// The notice after a command, and the question before one that can't be undone.
    private func withAlerts(_ view: some View) -> some View {
        view
            .phoneAlert(presenter.notice?.title ?? "", isPresented: isShowingNotice, presenting: presenter.notice) { _ in
                Button(FeedWording.okTitle, role: .cancel) {}
            } message: { notice in
                Text(notice.message)
            }
            // The question before Delete Episode, Unsubscribe, and Delete Feed… (FR14).
            .phoneAlert(presenter.confirmation?.title ?? "", isPresented: isConfirming, presenting: presenter.confirmation) { asked in
                Button(asked.confirmTitle, role: .destructive) {
                    presenter.confirm(asked, in: context)
                }
                Button(FeedWording.cancelTitle, role: .cancel) {}
            } message: { asked in
                Text(asked.message)
            }
    }

    /// Whether the notice's alert shows; dismissing it forgets the notice.
    private var isShowingNotice: Binding<Bool> {
        Binding(
            get: { presenter.notice != nil },
            set: { isPresented in
                if !isPresented { presenter.notice = nil }
            }
        )
    }

    /// Whether the confirmation's alert shows; dismissing it forgets the question.
    private var isConfirming: Binding<Bool> {
        Binding(
            get: { presenter.confirmation != nil },
            set: { isPresented in
                if !isPresented { presenter.confirmation = nil }
            }
        )
    }
}

extension View {
    /// The feed reader's presentations, over this view.
    func phoneFeedPresentations(_ model: PhoneAppModel) -> some View {
        modifier(PhoneFeedPresentations(model: model))
    }
}
