import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Feed Settings… on the iPhone (FR53, phases F1 and F4), over the Mac's own
/// `FeedInfoModel` and in the Mac's words: what the feed says of itself and
/// how TextMouth keeps it, each a row VoiceOver reads as one element; its
/// description; the folder its downloads go to; its two exceptions to the
/// feed settings; how listening continues; and the commands Unsubscribe
/// or Resubscribe, and Delete Feed….
///
/// VoiceOver's order:
/// - the feed's title (a heading), then Done;
/// - the rows: address, web site, author, items, last check, subscription
///   date, and a plain-http warning where it applies;
/// - the description's heading and text;
/// - "Downloads go to", a row that opens the list of folders, and the line
///   saying what choosing another does;
/// - under the heading "This Feed's Settings", the feed's two exceptions.
///   Each starts with a switch that names the global setting it follows, "Use
///   the global setting (Every item listed, newest 5 downloaded)", and the
///   feed's own controls after it are dimmed while that switch is on: the
///   "List and download" row and "How many of the newest", then "Delete
///   downloads after playing" and "Never delete played downloads";
/// - "When an episode ends", four choices with one selected, then Skip
///   finished episodes and Download the next episode before this one ends.
///   The heading and rows follow the feed's own noun, as its counts do;
/// - the switch that gives the feed a voice, speed, and pitch of its own
///   (FR23), or an audio speed and pitch, by what its items are, and those
///   settings while it is on (`PlaybackScopeControls`);
/// - last, in a section of their own, the subscription button and Delete
///   Feed…. Each asks first where the Mac's does, in an alert of the sheet's
///   own, and what it did is said by the runner once the alert has closed.
///
/// Every change is kept as it is made, as on the Mac. Nothing moves
/// VoiceOver's focus but a list of choices closing, which returns it to the
/// row that opened the list (the spec, "Focus on arrival and return").
struct PhoneFeedInfoSheet: View {
    /// What the sheet shows.
    @ObservedObject var model: FeedInfoModel
    /// The engine, observed so the items counted and the last check follow.
    @ObservedObject var center: FeedCenter
    /// Which folders hold feeds, which are no place for this feed's downloads.
    let feedFolders: LibraryFeedFolders
    /// Unsubscribes from the feed at once when that deletes nothing, or
    /// returns the question to ask first (FR14).
    let requestUnsubscribe: () -> FeedConfirmation?
    /// Unsubscribes, once the question given is confirmed, deleting only
    /// what it named.
    let onUnsubscribe: (FeedConfirmation) -> Void
    /// Subscribes again, checking the feed at once.
    let onResubscribe: () -> Void
    /// Asks for the Delete Feed question's words for the feed.
    let deleteFeedConfirmation: () -> FeedConfirmation?
    /// Deletes the feed as the question given said, once confirmed, which closes the sheet.
    let onDeleteFeed: (FeedConfirmation) -> Void
    /// Closes the sheet.
    let onDone: @MainActor () -> Void

    /// The question showing, Unsubscribe's or Delete Feed's, if any.
    @State private var confirmation: FeedConfirmation?
    /// No other device should see an interval passed on the way.
    @StateObject private var deletionDays = DownloadDaysDraft()
    /// The row whose list of choices is open, if any.
    @State private var openChoice: PhoneFeedInfo.ChoiceRow?
    @State private var folderReply = PhoneFeedFolderReply()
    /// The row whose list was last opened: `onDismiss` runs once `openChoice` is already nil, and focus returns here.
    @State private var lastOpenedChoice: PhoneFeedInfo.ChoiceRow?
    /// VoiceOver's focus, set only on return from a list of choices.
    @AccessibilityFocusState private var focusedRow: PhoneFeedInfo.ChoiceRow?

    /// A sheet for `model`, following `model.center`; `feedFolders` says which folders other feeds hold.
    init(
        model: FeedInfoModel,
        feedFolders: LibraryFeedFolders,
        requestUnsubscribe: @escaping () -> FeedConfirmation?,
        onUnsubscribe: @escaping (FeedConfirmation) -> Void,
        onResubscribe: @escaping () -> Void,
        deleteFeedConfirmation: @escaping () -> FeedConfirmation?,
        onDeleteFeed: @escaping (FeedConfirmation) -> Void,
        onDone: @escaping @MainActor () -> Void
    ) {
        _model = ObservedObject(wrappedValue: model)
        _center = ObservedObject(wrappedValue: model.center)
        self.feedFolders = feedFolders
        self.requestUnsubscribe = requestUnsubscribe
        self.onUnsubscribe = onUnsubscribe
        self.onResubscribe = onResubscribe
        self.deleteFeedConfirmation = deleteFeedConfirmation
        self.onDeleteFeed = onDeleteFeed
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Form {
                if let feed = model.feed {
                    let counts = center.counts(of: feed.id)
                    details(of: feed, counts: counts)
                    description(of: feed)
                    folder
                    ownSettings(noun: counts.noun)
                    // An unsubscribed feed still plays. Only a missing record
                    // takes these rows away, along with the other controls.
                    PhoneListeningOptions(
                        noun: ListeningOptionsWording.Noun(counts.noun),
                        global: model.globalEndOfBookBehavior,
                        continuation: $model.episodeEnd,
                        skipsFinished: $model.skipsFinishedEpisodes,
                        download: ($model.predownloadsNextEpisode, model.continuesToAnotherEpisode)
                    )
                    PlaybackScopeControls(
                        place: .feed(feed.id), library: model.library, defaults: model.defaults,
                        offering: PlaybackKind.kinds(of: counts.noun)
                    )
                    commands
                } else {
                    Section {
                        Text(FeedWording.feedGone)
                            .phonePrimaryText()
                            .phoneWholeWords()
                    }
                }
            }
            .navigationTitle(model.feed?.title ?? FeedWording.feedInfoTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.done, action: onDone)
            }
            .alert(confirmation?.title ?? "", isPresented: isConfirming, presenting: confirmation) { asked in
                Button(asked.confirmTitle, role: .destructive) {
                    confirmed(asked)
                }
                Button(CommonWording.cancel, role: .cancel) {}
            } message: { asked in
                Text(asked.message)
            }
            // A list of choices is a sheet of the app's own, never a menu, which wouldn't return focus (the spec,
            // "Choices"). Focus comes back to the row that opened it, which reads its new value.
            .sheet(item: $openChoice, onDismiss: {
                if let lastOpenedChoice { PhoneListFocus.focus(lastOpenedChoice, state: $focusedRow) }
                folderReply.pickerClosed()
            }, content: { row in
                choices(for: row)
            })
        }
        .phoneSheetEscape { onDone() }
        .onDisappear(perform: folderReply.close)
        .savingDownloadDays(deletionDays, in: model.ownDays, followsGlobal: model.deletesAfterGlobalDays)
    }

    // MARK: - Parts

    /// What the feed says of itself, and how TextMouth keeps it, its items counted as `counts`.
    private func details(of feed: Feed, counts: FeedItemCounts) -> some View {
        Section {
            row(FeedWording.addressLabelInInfo, feed.feedURL.absoluteString)
            if let site = feed.siteLink {
                row(FeedWording.siteLabel, site.absoluteString)
            }
            if let author = feed.author, !author.isEmpty {
                row(FeedWording.authorLabel, author)
            }
            row(FeedWording.itemsLabel(counts.noun), FeedWording.countsPhrase(counts))
            row(FeedWording.lastCheckLabel, center.checkWording(of: feed.id, now: Date()).visible)
            row(FeedWording.subscribedLabel, FeedWording.itemDate(feed.subscribedDate))
            if let unsubscribed = feed.unsubscribedDate {
                row(FeedWording.unsubscribedLabel, FeedWording.itemDate(unsubscribed))
            }
            if feed.usesInsecureTransport {
                row(FeedWording.securityLabel, FeedWording.insecureNote)
            }
        }
    }

    /// One labelled value, read as one element.
    private func row(_ name: String, _ value: String) -> some View {
        PhoneValueRow(name: name, value: value).readAsOneElement()
    }

    /// The feed's description under its heading, as formatted text named with the feed's title, as the Mac's is.
    @ViewBuilder
    private func description(of feed: Feed) -> some View {
        if let notes = feed.descriptionNotes {
            Section {
                FormattedNotesArea(notes: notes)
                    .frame(minHeight: 160)
            } header: {
                Text(FeedWording.descriptionLabel)
                    .phoneSecondaryText()
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    // MARK: - The Folder

    /// The folders the feed's downloads may go to: any but another feed's, with a stand-in while its own is gone.
    private var folderOptions: [LibraryFolderOption] {
        model.folderOptions(feedFolders: feedFolders)
    }

    /// "Downloads go to": the row naming the folder the feed's items are listed in, which opens the list of folders, and
    /// the Mac's line saying what choosing another does, read where it stands.
    private var folder: some View {
        let value = PhoneFeedInfo.folderValue(path: model.folderPath, options: folderOptions)
        return Section {
            choiceRow(.folder, name: FeedWording.folderInfoCaption, label: FeedWording.folderInfoLabel, value: value)
            PhoneReadableCaption(FeedWording.folderInfoHelp)
        }
    }

    // MARK: - This Feed's Settings

    /// The feed's two exceptions to the feed settings, under the Mac's heading, the first worded with `noun`, what the
    /// feed's items are called. Each is a switch naming the global setting it follows, then the feed's own controls,
    /// dimmed while the switch is on, as the Mac dims them.
    private func ownSettings(noun: FeedWording.ItemNoun) -> some View {
        let global = model.globalSettings
        let policy = model.itemPolicy
        let followsPolicy = model.usesGlobalItemPolicy
        return Section {
            PhoneSwitchRow(
                item: PhoneFeedInfo.followsGlobalItemPolicy(global.itemPolicy),
                isOn: Binding(get: { model.usesGlobalItemPolicy }, set: { model.usesGlobalItemPolicy = $0 })
            )
            choiceRow(
                .itemPolicy,
                name: FeedWording.listAndDownloadLabel,
                label: FeedWording.listAndDownloadLabel,
                value: FeedWording.itemPolicyTitle(policy, noun: noun),
                hint: FeedWording.itemPolicyHint(policy.choice, count: policy.newestCount, noun: noun),
                isEnabled: !followsPolicy
            )
            // Dimmed under "downloads by hand", which counts none, as on the Mac; the number is kept for the next choice.
            PhoneStepperRow(
                adjustment: .feedNewestCount(noun: noun),
                value: Binding(
                    get: { Double(model.itemPolicy.newestCount) },
                    set: { model.itemPolicy.newestCount = Int($0.rounded()) }
                ),
                isEnabled: !followsPolicy && policy.usesNewestCount
            )
            // When a change takes effect, which nothing else says: left where VoiceOver and braille read it, as on the Mac.
            PhoneReadableCaption(FeedWording.itemPolicyQuietNote)
            PhoneSwitchRow(
                item: PhoneFeedInfo.followsGlobalDeleteDays(global.deleteDownloadsDaysAfterPlayed),
                isOn: Binding(get: { model.deletesAfterGlobalDays }, set: { model.deletesAfterGlobalDays = $0 })
            )
            PhoneThresholdRows(
                adjustment: .feedDeleteDownloadsDays,
                offSwitch: .neverDeletePlayedDownloads,
                rule: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed,
                value: deletionDays.editing(model.ownDays),
                isEnabled: !model.deletesAfterGlobalDays
            )
        } header: {
            Text(FeedWording.ownSettingsHeading)
                .phoneSecondaryText()
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: - Lists of Choices

    /// A row that opens a list of choices, saying the current one as its value: one element, labelled `label`, with `hint`
    /// while it can be opened. A row that can't stays in its place, dimmed, with no hint.
    private func choiceRow(
        _ row: PhoneFeedInfo.ChoiceRow,
        name: String,
        label: String,
        value: String,
        hint: String = "",
        isEnabled: Bool = true
    ) -> some View {
        PhoneValueRow(name: name, value: value)
            .choiceButton(label: label, hint: isEnabled ? hint : "", isDisabled: !isEnabled) {
                lastOpenedChoice = row
                openChoice = row
            }
            .accessibilityFocused($focusedRow, equals: row)
    }

    /// The list of choices `row` opens: the folders the feed's downloads may go to, or the three "List and download"
    /// choices, each titled with the feed's own number and noun.
    @ViewBuilder
    private func choices(for row: PhoneFeedInfo.ChoiceRow) -> some View {
        switch row {
        case .folder:
            PhoneFeedFolderChoices(
                title: FeedWording.folderInfoLabel, library: model.library, picker: .feedDownloads(feedFolders),
                options: folderOptions, selected: model.folderPath, reply: folderReply
            ) { path in
                model.chooseFolder(atPath: path)
            }
        case .itemPolicy:
            let policy = model.itemPolicy
            PhoneChoiceSheet(
                title: FeedWording.listAndDownloadLabel,
                choices: PhoneSettingsModel.feedItemPolicyChoices(
                    newestCount: policy.newestCount,
                    noun: center.counts(of: model.feedID).noun
                ),
                selected: policy.choice
            ) { choice in
                model.itemPolicy.choice = choice
            }
        }
    }

    // MARK: - Ending the Subscription

    /// Unsubscribe or Resubscribe by the feed's state, then Delete Feed…, each with the Mac's hint.
    private var commands: some View {
        let toggle = FeedSubscriptionToggle(
            isSubscribed: model.feed?.isSubscribed != false,
            unsubscribeAsks: model.unsubscribeAsks
        )
        return Section {
            PhoneActionButton(title: toggle.title, role: toggle.isDestructive ? .destructive : nil) {
                if toggle.isSubscribed {
                    // At once when it deletes nothing; otherwise asked.
                    confirmation = requestUnsubscribe()
                } else {
                    onResubscribe()
                }
            }
            .accessibilityHint(toggle.hint)
            PhoneActionButton(title: FeedWording.deleteFeedTitle, role: .destructive) {
                confirmation = deleteFeedConfirmation()
            }
            .accessibilityHint(FeedWording.deleteFeedHint)
        }
    }

    // MARK: - Questions

    /// Whether the question's alert shows; dismissing it forgets the question.
    private var isConfirming: Binding<Bool> {
        Binding(
            get: { confirmation != nil },
            set: { isPresented in
                if !isPresented { confirmation = nil }
            }
        )
    }

    /// Does what the question `asked` asked about, once confirmed: Unsubscribe, or Delete Feed… (FR14). Feed Settings asks about no item.
    private func confirmed(_ asked: FeedConfirmation) {
        switch asked.kind {
        case .unsubscribe:
            onUnsubscribe(asked)
        case .deleteFeed:
            onDeleteFeed(asked)
        case .deleteItem, .deleteDownload:
            break
        }
    }
}
