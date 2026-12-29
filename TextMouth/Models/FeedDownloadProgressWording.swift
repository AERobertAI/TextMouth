import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Downloads Waiting Apart (FR10)

/// The newest-N rule's downloads that wait rather than run (FR11), counted
/// apart from the downloads under way by their reason (FR10): those put off
/// until this Mac is on a network without data limits, and those waiting
/// for room on this Mac. Each such item's row says "Waiting to Download"
/// and why (`FeedItemState.waiting`).
struct FeedDownloadWaits: Equatable, Sendable {
    /// The downloads waiting until this Mac is on a network without data
    /// limits: offline, or on a network with them.
    var network = 0
    /// The downloads waiting for room on this Mac.
    var room = 0

    /// Whether no download waits.
    var isEmpty: Bool {
        network == 0 && room == 0
    }
}

// MARK: - What Cancel Stopped Comes Back (REV14 Feeds 5)

/// How the downloads the feed downloads section's Cancel stops come back
/// (`FeedCenter.comingBack(of:)`): those the newest-N rule downloads again
/// by itself once their feeds' next checks have ended, and those only the
/// listener's Download brings back, as a feed that downloads by hand, or
/// one unsubscribed from, never downloads by itself, nor does any feed an
/// item outside its newest, or one the listener made theirs.
struct FeedCancelReturn: Equatable, Sendable {
    /// The downloads the rule downloads again by itself.
    var byItself = 0
    /// The downloads only Download brings back.
    var byDownload = 0
}

// MARK: - The Words (FR10)

/// The words of the feed downloads under way (FR10), kept in one place so
/// the Library window's feed downloads section, VoiceOver's announcements,
/// Speak Download Progress, and the tests say the same thing. Sizes and the
/// time left are worded as the import overlay words them
/// (`ImportProgressWording`).
enum FeedDownloadProgressWording {
    /// The section's title, which VoiceOver reads first.
    static var title: String {
        // Translators: Heading of active feed downloads section in Library. Title case.
        InterfaceText.line("feedDownloadProgress.title", "Feed Downloads")
    }
    /// How often the section shows its downloads' progress anew, in
    /// seconds: the bytes of the download under way come many times a
    /// second, and what a braille display shows and VoiceOver reads should
    /// change every few seconds, as the import overlay's time on a book
    /// does (`ImportProgressWording.timeOnBookStep`).
    static let refreshInterval: TimeInterval = ImportProgressWording.timeOnBookStep

    // MARK: The Section's Lines

    /// The downloads done of the total, as the section's count says it,
    /// with those that failed: "3 of 9 done", "3 of 9 done, 1 failed".
    static func count(done: Int, of total: Int, failed: Int) -> String {
        // A download that failed is done too.
        // Translators: Feed Downloads progress count (includes failed). First %lld: done; second: total.
        let count = InterfaceText.line("feedDownloadProgress.count", "\(number: done) of \(number: total) done")
        guard failed > 0 else { return count }
        // Translators: Count of failed feed downloads (after done count) or failed ZIP book imports. %lld: count.
        let failedCount = InterfaceText.line("common.countFailed", "\(number: failed) failed")
        return SentenceWording.commaJoined([count, failedCount])
    }

    /// The download under way, its number among the run's downloads, its
    /// feed, and what it is doing, when there is something to say: "Download
    /// 3 of 9: “Ep. 368” from Finish It!, 40% of 63 MB".
    static func item(_ title: String, feed feedTitle: String, number: Int, of total: Int, doing activity: String?) -> String {
        // Translators: Active item in Feed Downloads. First %lld: index; second: total. First %@: item title; second: feed title.
        let item = InterfaceText.line("feedDownloadProgress.item", "Download \(number: number) of \(number: total): “\(title)” from \(feedTitle)")
        guard let activity else { return item }
        return SentenceWording.commaJoined([item, activity])
    }

    /// How far a download's file has come: its percent of the size the
    /// server gives, or, before it does, the size its feed gives, "40% of
    /// 63 MB"; the bytes alone when neither gives a size, "12 MB so far";
    /// nil before any byte of a file of unknown size. VoiceOver reads "40%"
    /// as 40 percent.
    static func transfer(_ progress: BookDownloadProgress) -> String? {
        if progress.totalBytes > 0 {
            // Translators: Feed download progress (known size). %lld: percent. %@: size with unit (63 MB).
            return InterfaceText.line("feedDownloadProgress.transfer.count", "\(number: progress.percent)% of \(ImportProgressWording.size(progress.totalBytes))")
        }
        if progress.completedBytes > 0 {
            // Translators: Feed download progress (unknown size). %@: received bytes with unit (12 MB).
            return InterfaceText.line("feedDownloadProgress.transfer.value", "\(ImportProgressWording.size(progress.completedBytes)) so far")
        }
        return nil
    }

    /// What a download is doing once its file has come, or its article's
    /// page has been read: its book is being imported.
    static var addingToLibrary: String {
        // Translators: Feed download status after comma; importing downloaded file. Lowercase, no full stop.
        InterfaceText.line("feedDownloadProgress.addingToLibrary", "adding it to the library")
    }

    /// What the section says once Cancel is pressed, in place of the time
    /// left, while the download under way, already being added to the
    /// library, finishes: the import overlay's words for the same moment.
    static var cancelling: String { ImportProgressWording.cancellingLine }

    /// The downloads waiting apart, a line for each reason with any: "2
    /// waiting until this Mac is on a network without data limits", which
    /// covers a Mac offline too (REV13 item 4), "1 waiting for room on this
    /// Mac".
    /// On an iPhone (`isPhone`) the lines name "this iPhone".
    static func waits(_ waits: FeedDownloadWaits, isPhone: Bool = ThisDevice.isPhone) -> [String] {
        var lines: [String] = []
        if waits.network > 0, isPhone {
            // Translators: iPhone Feed Downloads line (includes offline). %lld: waiting downloads.
            lines.append(InterfaceText.line("feedDownloadProgress.waits.networkPhone", "\(number: waits.network) waiting until this iPhone is on a network without data limits"))
        } else if waits.network > 0 {
            // Translators: Feed Downloads line (includes offline Mac). %lld: waiting downloads.
            lines.append(InterfaceText.line("feedDownloadProgress.waits.network", "\(number: waits.network) waiting until this Mac is on a network without data limits"))
        }
        if waits.room > 0, isPhone {
            // Translators: iPhone Feed Downloads line. %lld: downloads waiting for storage.
            lines.append(InterfaceText.line("feedDownloadProgress.waits.roomPhone", "\(number: waits.room) waiting for room on this iPhone"))
        } else if waits.room > 0 {
            // Translators: Feed Downloads line. %lld: downloads waiting for disk space.
            lines.append(InterfaceText.line("feedDownloadProgress.waits.room", "\(number: waits.room) waiting for room on this Mac"))
        }
        return lines
    }

    /// The waiting downloads' lines as sentences, to follow another.
    private static func waitSentences(_ waits: FeedDownloadWaits) -> [String] {
        Self.waits(waits).map {
            // Translators: Ends sentence or spoken clause with a period. %@: text without period. Use target language's period.
            InterfaceText.line("common.valuePeriod", "\($0).")
        }
    }

    // MARK: What VoiceOver Reads

    /// What VoiceOver reads for the section: the title, then each line it
    /// shows, as sentences, "Feed Downloads: 2 of 9 done. Download 3 of 9:
    /// “Ep. 368” from Finish It!, 40% of 63 MB. About 4 minutes left. 2
    /// waiting until this Mac is on a network without data limits."
    static func spokenStatus(_ lines: [String]) -> String {
        ImportProgressWording.spokenStatus(title: title, lines: lines)
    }

    /// What Speak Download Progress says while no download runs, with the
    /// downloads waiting apart, if any: "No feed download is under way. 2
    /// waiting until this Mac is on a network without data limits."
    static func noneUnderWay(waits: FeedDownloadWaits) -> String {
        SentenceWording.joined([noDownloadUnderWay] + waitSentences(waits))
    }

    /// The first sentence of what Speak Download Progress says while no
    /// download runs.
    static var noDownloadUnderWay: String {
        // Translators: Announced by Speak Download Progress when idle.
        InterfaceText.line("feedDownloadProgress.noDownloadUnderWay", "No feed download is under way.")
    }

    // MARK: What VoiceOver Hears Unasked

    /// Announced as a run of downloads that has run long passes a quarter
    /// of its downloads: "Feed downloads: 3 of 12 done, about 4 minutes
    /// left." The time left is said when there is an estimate.
    static func quarter(done: Int, of total: Int, failed: Int, secondsLeft: TimeInterval?) -> String {
        let counted = count(done: done, of: total, failed: failed)
        guard let timeLeft = timeLeftPhrase(secondsLeft) else {
            // Translators: Milestone announcement during feed downloads. %@: count ("3 of 12 done").
            return InterfaceText.line("feedDownloadProgress.quarter.count", "Feed downloads: \(counted).")
        }
        // Translators: Feed downloads milestone. First %@: count ("3 of 12 done"); second: lowercase time left ("about 4 minutes left").
        return InterfaceText.line("feedDownloadProgress.quarter.countAndTimeLeft", "Feed downloads: \(counted), \(timeLeft).")
    }

    /// Announced once as a run TextMouth started by itself, which nobody
    /// heard begin, has run long, before any of its quarters: "Feed
    /// downloads: 9 under way, about 4 minutes left." (feed review item 17).
    /// `count` counts the downloads not yet done, the one under way among
    /// them; the time left is said when there is an estimate.
    static func underWay(_ count: Int, secondsLeft: TimeInterval?) -> String {
        guard let timeLeft = timeLeftPhrase(secondsLeft) else {
            // Translators: Announced during automatic feed downloads. %lld: remaining.
            return InterfaceText.line("feedDownloadProgress.underWay.downloadsCount", "Feed downloads: \(number: count) under way.")
        }
        // Translators: Announced during automatic feed downloads. %lld: remaining. %@: lowercase time left ("about 4 minutes left").
        return InterfaceText.line("feedDownloadProgress.underWay.downloads", "Feed downloads: \(number: count) under way, \(timeLeft).")
    }

    /// "about 4 minutes left" for an estimate of `secondsLeft`, and nil
    /// without one.
    private static func timeLeftPhrase(_ secondsLeft: TimeInterval?) -> String? {
        secondsLeft.map { ImportProgressWording.lowercasedFirst(ImportProgressWording.timeLeft($0)) }
    }

    /// Announced as a run of downloads that ran long ends: "Feed downloads
    /// finished: 8 downloaded, 1 failed." Only the counts that are not 0
    /// are said, or "none downloaded" when both are, and the downloads left
    /// waiting follow. Each failed item's row says why.
    static func finished(downloaded: Int, failed: Int, waits: FeedDownloadWaits) -> String {
        var counts: [String] = []
        if downloaded > 0 {
            // Translators: Feed download run summary and feed item count. %lld: number downloaded.
            counts.append(InterfaceText.line("common.countDownloaded", "\(number: downloaded) downloaded"))
        }
        if failed > 0 {
            // Translators: Count of failed feed downloads (after done count) or failed ZIP book imports. %lld: count.
            counts.append(InterfaceText.line("common.countFailed", "\(number: failed) failed"))
        }
        let what = counts.isEmpty
            // Translators: Fragment in feed downloads finished announcement. Lowercase.
            ? InterfaceText.line("feedDownloadProgress.finished.downloaded", "none downloaded")
            : SentenceWording.commaJoined(counts)
        // Translators: Announced after a feed download run. %@: counts ("8 downloaded, 1 failed", "none downloaded").
        let finished = InterfaceText.line("feedDownloadProgress.finished.downloads", "Feed downloads finished: \(what).")
        return SentenceWording.joined([finished] + waitSentences(waits))
    }

    /// Announced as a run of one download that ran long ends: "Finished
    /// downloading “Ep. 368”.", or, when it failed, "Could not download
    /// “Ep. 368”.", whose row says why; the downloads left waiting follow.
    static func finished(download title: String, failed: Bool, waits: FeedDownloadWaits) -> String {
        let ending = failed
            // Translators: Announced when a long feed download fails. %@: item title.
            ? InterfaceText.line("feedDownloadProgress.finished.failed", "Could not download “\(title)”.")
            // Translators: Announced after one long feed download. %@: episode or article title.
            : InterfaceText.line("feedDownloadProgress.finished.downloading", "Finished downloading “\(title)”.")
        return SentenceWording.joined([ending] + waitSentences(waits))
    }

    /// Announced as Cancel stops the downloads (FR14), once VoiceOver's
    /// focus has moved to the list (REV13 item 3): the one stopped by its
    /// title, as Cancel Download says it ("Stopped downloading
    /// “Ep. 368”."), or how many ("Stopped 6 feed downloads."), the rule's
    /// waiting ones among them; then the download that finishes all the
    /// same, `finishing`, because its book was already being added to the
    /// library; then, with anything stopped, how what stopped comes back,
    /// as `comingBack` counts it (`comingBack(_:)`, REV14 feeds 5). With
    /// nothing stopped and nothing finishing, no download was under way.
    static func cancelled(stopped titles: [String], finishing: String?, comingBack: FeedCancelReturn) -> String {
        var sentences: [String] = []
        switch titles.count {
        case 0:
            if finishing == nil {
                sentences.append(noDownloadUnderWay)
            }
        case 1:
            sentences.append(FeedWording.downloadCancelled(title: titles[0]))
        default:
            // Translators: Announced when Cancel stops feed downloads. %lld: count, including waiting ones.
            sentences.append(InterfaceText.line("feedDownloadProgress.cancelled.other", "Stopped \(number: titles.count) feed downloads."))
        }
        if let finishing {
            // As Cancel Download says it when it comes too late.
            sentences.append(FeedWording.alreadyBeingAdded(title: finishing))
        }
        if let back = Self.comingBack(comingBack) {
            sentences.append(back)
        }
        return SentenceWording.joined(sentences)
    }

    /// How the downloads Cancel stops come back, as `comingBack` counts them
    /// (REV14 feeds 5), said only of what will happen: when the newest-N
    /// rule downloads every one again by itself, that it does
    /// (`retryAfterCancel`); when it downloads none, that Download gets them
    /// back; when it downloads some, how many, and that Download gets back
    /// the others; nil when nothing stopped.
    static func comingBack(_ comingBack: FeedCancelReturn) -> String? {
        // The name of the command the listener chooses, as its menu shows it.
        let downloadName = FeedWording.title(of: .download, isArticle: false)
        switch (comingBack.byItself, comingBack.byDownload) {
        case (0, 0):
            return nil
        case (_, 0):
            return retryAfterCancel
        case (0, let byDownload):
            return byDownload == 1
                // Translators: Follows Cancel announcement (one manual download). %@: Download command.
                ? InterfaceText.line("feedDownloadProgress.comingBack.chooseRow", "To download it again, choose \(downloadName) on its row.")
                // Translators: Follows Cancel announcement (several manual downloads). %@: Download command.
                : InterfaceText.line("feedDownloadProgress.comingBack.rows", "To download them again, choose \(downloadName) on their rows.")
        case let (byItself, byDownload):
            let again = byItself == 1
                // Translators: Follows Cancel announcement when one stopped download will retry by itself.
                ? InterfaceText.line("feedDownloadProgress.comingBack.check", "TextMouth downloads 1 of them again at its feed's next check, or the next time it opens.")
                // Translators: Follows Cancel announcement for downloads that will retry by themselves. %lld: count.
                : InterfaceText.line("feedDownloadProgress.comingBack.checks", "TextMouth downloads \(number: byItself) of them again at their feeds' next checks, or the next time it opens.")
            let others = byDownload == 1
                // Translators: Follows Cancel announcement (one remaining manual download). %@: Download command.
                ? InterfaceText.line("feedDownloadProgress.comingBack.otherOne", "To download the other one again, choose \(downloadName) on its row.")
                // Translators: Follows Cancel announcement (remaining manual downloads). %lld: count. %@: Download command.
                : InterfaceText.line("feedDownloadProgress.comingBack.other", "To download the other \(number: byDownload) again, choose \(downloadName) on their rows.")
            return SentenceWording.joined([again, others])
        }
    }

    /// When TextMouth downloads again by itself what Cancel stopped (FR14),
    /// when the newest-N rule downloads every one of them by itself: the
    /// rule's next pass after each feed's next check, never sooner, or the
    /// first pass when TextMouth next opens.
    static var retryAfterCancel: String {
        // Translators: Follows Cancel announcement when newest-N rule will retry.
        InterfaceText.line("feedDownloadProgress.retryAfterCancel", "TextMouth downloads each feed's newest again at its next check, or the next time it opens.")
    }

    // MARK: The Section's Controls

    /// What VoiceOver calls the Cancel button: the import overlay has a
    /// Cancel too, so the name says what it cancels.
    static var cancelButtonLabel: String {
        // Translators: Label of Feed Downloads Cancel button (distinct from import Cancel). Title case.
        InterfaceText.line("feedDownloadProgress.cancelButtonLabel", "Cancel Feed Downloads")
    }

    /// What VoiceOver says the Cancel button does (FR14): it stops every
    /// feed download, whoever asked for it, the rule's waiting for a network
    /// or for room too, and deletes what they had downloaded; then how what
    /// it would stop now comes back, as `comingBack` counts it and Cancel
    /// would say it (`comingBack(_:)`, REV14 feeds 5).
    static func cancelButtonHint(_ comingBack: FeedCancelReturn) -> String {
        // Translators: Hint of Cancel button in Feed Downloads section.
        let stops = InterfaceText.line("feedDownloadProgress.cancelButtonHint", "Stops every feed download, including those waiting, and deletes what they had downloaded.")
        guard let back = Self.comingBack(comingBack) else { return stops }
        return SentenceWording.joined([stops, back])
    }

    /// What VoiceOver calls the section's bar, which counts every download
    /// of the run, the one under way by its bytes.
    static var overallBarLabel: String {
        // Translators: Label of overall progress bar in Feed Downloads.
        InterfaceText.line("feedDownloadProgress.overallBarLabel", "All feed downloads")
    }
}
