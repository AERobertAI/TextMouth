# Feeds on the iPhone
<!-- id: feeds-on-iphone; keys: iPhone, podcast, Add Feed, Feeds section, Feed Info, Show Description, Feed Downloads, episode rows; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift; status: incomplete; issues: FR53 -->

Part of [TextMouth's documentation](../../README.md).
The iPhone subscribes to podcasts and article feeds, lists their episodes and articles in the Library, downloads them, and plays them in the reader.
It uses the Mac's feed engine and the Mac's words, so [Podcasts and article feeds](feeds.md) says what each row, count, and command means; this page says where they are on the iPhone.
If you sync (see [Syncing on the iPhone](syncing-on-iphone.md)), feeds you subscribe to on the Mac arrive too, and each device keeps its own downloads.

## Subscribing
<!-- id: iphone-feeds-subscribing; keys: Add to Library, Add Feed, address, search, folder; src: TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift -->

Choose Add to Library, then Add Feed….
The sheet closes and the Add Feed sheet opens, with focus on the address field.
Its order is its heading, Cancel, the address, Subscribe, the row naming the folder the feed's own folder goes in, and then the results of a search, each one element with its title and author.
It is the Mac's sheet, and the feed's folder goes in the folder the Library was showing when it can.

## Feeds in the Library
<!-- id: iphone-feeds-library; keys: Feeds section, Library view, feed folder, episode rows, Back, Delete Download; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneLibraryChoices.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift -->

- A Feeds section lists each feed in one row, in the Mac's words: its title, Feed, its episodes counted, and its last check.
  The Library view sheet offers Feeds, and any view that lists feeds, once there is a feed.
- Opening a feed's row opens its folder, which lists its episodes or articles, newest first, under a summary line; Back returns focus to the feed's row.
- An episode's row says its state in the Mac's words ("Not downloaded", "Downloading, 40 percent", "Downloaded", "Played") and the place you stopped at.
  A double tap opens an episode in the reader, downloading it first when it isn't here; the reader opening says that download's end.
- Each row's commands are on VoiceOver's Actions rotor and in its context menu, under the Mac's names:
  - a feed's: Check Feed, Feed Info…, Mark All Played, Unsubscribe… or Resubscribe, and Delete Feed…;
  - an episode's: Open, Download, Cancel Download, Delete Download, Mark Played or Mark Unplayed, Show Description…, and Delete Episode….
  A downloaded episode's book row offers the same, beside the book's own.
- A command that takes its row away, Delete Download, Delete Episode…, or Delete Feed…, leaves focus on the row now in its place: the row that took its identity, else the next row, else the one before.
- Not on the iPhone yet: Move to Library… and Show in Finder, which is the Mac's.

## Feed Info and Show Description
<!-- id: iphone-feeds-info; keys: Feed Info, Show Description, description, Unsubscribe, Delete Feed, address, web site, web link; src: TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedItemDescriptionSheet.swift, TextMouth/Views/Reader/FormattedNotesArea.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift; status: incomplete; issues: FU46 -->

- Feed Info… reads its title as a heading, Done, rows for the address, web site, author, items, last check, subscription date, and a warning for a plain-http address, then the description as formatted text, then Unsubscribe or Resubscribe and Delete Feed….
  Each of those two asks first, as the Mac does, and says what it did once its alert has closed.
  The feed's own settings and its download folder are not here yet.
- Show Description… reads the episode's title as a heading, Close, a line of its feed, date, and duration, and its text as formatted text, and then its web page.
  Focus starts on the text.
- The description and the text are formatted text, named "Description of" and the title, as the reader's is: one element to a paragraph, with the lists, emphasis, headings, and links the feed's description has.
  A link to a web or mail address is a link: a double tap asks "Open example.com in your browser?", with Cancel first and the default, and Open opens it in your browser or mail app.
  Ask before opening web links, under Reading in Settings, covers it (see [Web links in formatted text](reader-on-iphone.md#web-links-in-formatted-text)); a link has no touch-and-hold menu, so there is no Copy Link.
- VoiceOver stays where you moved it in the notes: it is not pulled back to the text.
  That is by the code and has not been tried on a phone (FU46).

## Downloads
<!-- id: iphone-feeds-downloads; keys: Feed Downloads, Cancel Feed Downloads, background, suspended, cellular, Wi-Fi, app switcher; src: TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Models/FeedDownloadProgressWording.swift, TextMouth/Services/Feeds/FeedBackgroundTransfers.swift; status: incomplete; issues: FR53 -->

- An episode's download goes on with the screen locked or another app in front: iOS carries it, and wakes TextMouth to add the episode to its feed's folder.
  The few episodes next in line download at the same time, and each is added in its turn.
- Closing TextMouth from the app switcher stops every download; the next time you open TextMouth they start again, from where they stopped when the server allows.
- An episode uses cellular data only with Download on cellular on, in Settings; otherwise it waits for Wi-Fi.
  VoiceOver says so as the download begins, as in "A map you can touch waits for Wi-Fi: Download on cellular is off in Settings."; its row says "Downloading" meanwhile.
  The episodes TextMouth downloads by itself wait for a network without data limits, as on the Mac, and say so.
- An article's page is fetched while TextMouth is open, as before.
- A Feed Downloads card at the top of the Library says how many are done and which is under way, with Cancel Feed Downloads after it.
  A download that waits says why in the Mac's words, naming this iPhone: for a network without data limits, or for room.
- VoiceOver says "Downloading" as a download you asked for starts and its result as it ends, as in "A map you can touch, Downloaded" or "Download Failed" with the reason.
  A download the newest-episodes rule made by itself says nothing, and nothing is said while TextMouth is in the background: the row says how a download ended when you next read it.
- All of this is by the code and Apple's documentation; none of it has been tried on an iPhone.

## Checking feeds in the background
<!-- id: iphone-feeds-background-refresh; keys: Background App Refresh, refresh interval, BGAppRefreshTask, Low Power Mode, iOS decides; src: TextMouth/Phone/PhoneFeedRefresh.swift, TextMouth/Platform/iOS/Services/PhoneFeedRefreshTask.swift, TextMouth/Services/Feeds/FeedCenter.swift -->

- TextMouth asks iOS for time to check every feed in the background, no sooner than the hours of "Refresh feeds every" after it last asked.
  iOS picks the moment, by how often you open TextMouth, the battery, and the network, so a check may come hours later, and never comes in Low Power Mode.
- With "Only at launch and when I ask" on, or no subscribed feed, TextMouth asks for none.
- With Background App Refresh off for TextMouth in the iPhone's own Settings, iOS gives no time at all, and the Feeds section says so.
- A check in the background says nothing aloud, and stops when iOS says its time is up; a feed it did not reach is checked the next time.
  It never uses a network with data limits, as the Mac's own checks never do.

## Settings for feeds
<!-- id: iphone-feeds-settings; keys: Feeds section, Download on cellular, Refresh feeds every, List and download, How many of the newest, Delete downloads after playing; src: TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Phone/PhoneSettingsWording.swift, TextMouth/Phone/PhoneDefaults.swift; status: incomplete; issues: FR53 -->

Settings has a Feeds section, after Transcription, with the Mac's settings in the Mac's words ([Feed settings](feed-listening-and-settings.md)), in this order:
- "Refresh every feed when TextMouth opens", a switch;
- "Refresh feeds every", a number of hours you swipe up or down to change, whose hint is "iOS refreshes no sooner than this, when it allows.", then the switch "Only at launch and when I ask", which dims the hours;
- "List and download", a row that says the choice in force and opens the Mac's three choices, then "How many of the newest", dimmed while downloads are by hand;
- "Delete downloads after playing", a number of days, then the switch "Never delete played downloads";
- "Download on cellular", a switch, off until you turn it on, which is this iPhone's own and is not in config.json.
  Its hint says that it lets an episode you ask for download over cellular data, and that while it is off the episode waits for Wi-Fi, as the episodes TextMouth downloads by itself always do.

A change of List and download is announced once it takes effect, ten seconds after the last change, as on the Mac.
These settings are this iPhone's own: sync does not carry them, so the Mac's stay as they are.
A feed's own choices, made in the Mac's Feed Info, do sync and apply here in place of these, and can't be changed here yet.
The Mac's two "When New Episodes Arrive" switches are not here: the iPhone shows no alert or notification for new episodes yet.

## What is not here yet
<!-- id: iphone-feeds-not-yet; keys: OPML, Feed Info options, Move to Library, notifications, listening options; src: TextMouth/Phone/PhoneFeedRows.swift; status: incomplete; issues: FR53 -->

- Importing and exporting subscriptions (OPML), a feed's own settings in Feed Info, Move to Library…, the alert and notification for new episodes, and a folder's listening options come with a later phase.
