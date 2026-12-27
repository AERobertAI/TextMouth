import Foundation
import TextMouthBase
import TextMouthParsers

/// What Feed Settings… on the iPhone says of the parts the feed's listener can
/// change (FR53, phase F4): the folder its downloads go to, and its two
/// exceptions to the feed settings, "List and download" with its number and
/// the days before a played download is deleted.
///
/// Every word is the Mac's (`FeedWording`, `FeedThresholdWording`): this only
/// puts the Mac's words into the phone's rows, a switch, a row of choices, and
/// a stepper. Each exception follows the setting in Settings, Feeds until its
/// switch, which names that setting's value, is turned off: "Use the global
/// setting (Every item listed, newest 5 downloaded)". A plain type that
/// compiles on both apps, so the Mac's test host tests it.
enum PhoneFeedInfo {
    // MARK: - Which Row a List of Choices Returns To

    /// A row of Feed Settings that opens a list of choices, which VoiceOver's
    /// focus returns to as the list closes.
    enum ChoiceRow: String, Identifiable, Hashable, Sendable {
        /// The folder the feed's downloads go to.
        case folder
        /// The feed's own "List and download" choice.
        case itemPolicy

        var id: String { rawValue }
    }

    // MARK: - The Folder

    /// What the folder row shows and speaks as its value: the label of the
    /// folder at `path` among `options`, or the stand-in for a feed whose
    /// folder has gone ("Choose a folder").
    static func folderValue(path: String, options: [LibraryFolderOption]) -> String {
        options.first { $0.path == path }?.label ?? FeedWording.chooseFolderOption
    }

    /// The folders the feed's downloads may go to, as the list's choices.
    static func folderChoices(_ options: [LibraryFolderOption]) -> [PhoneChoice<String>] {
        options.map { PhoneChoice(id: $0.path, label: $0.label) }
    }

    // MARK: - List and Download

    /// The switch that makes the feed follow the global "List and download"
    /// choice, which it names as Settings words it: "Use the global setting
    /// (Every item listed, newest 5 downloaded)".
    static func followsGlobalItemPolicy(_ global: FeedItemPolicy) -> PhoneSettingsSwitch {
        followsGlobal(FeedWording.itemPolicyTitle(global, noun: nil))
    }

    // MARK: - Deleting Played Downloads

    /// The switch that makes the feed follow the global days before a played
    /// download is deleted, which it names as the Mac's caption does: "Use
    /// the global setting (Delete downloads after playing: 7 days)".
    static func followsGlobalDeleteDays(_ global: Int) -> PhoneSettingsSwitch {
        followsGlobal(FeedThresholdWording.deleteDownloadsAfterPlaying.caption(global, rule: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed))
    }

    /// A "Use the global setting" switch naming `globalCaption`, the global
    /// setting's value, with the phone's hint.
    private static func followsGlobal(_ globalCaption: String) -> PhoneSettingsSwitch {
        PhoneSettingsSwitch(title: FeedWording.useGlobal(globalCaption), hint: followsGlobalHint)
    }

    /// What a "Use the global setting" switch does, as its hint: the Mac's
    /// sentence (`FeedWording.useGlobalHint`) in a switch's words. The Mac's
    /// control is a checkbox, "When checked, … uncheck it …", which a switch,
    /// read by VoiceOver as on or off, is not.
    static var followsGlobalHint: String {
        // Translators: VoiceOver hint of a switch in an iPhone feed's Feed Settings that makes the feed follow the setting of the same name in TextMouth's Settings. %@ is the name of the Feeds section of Settings. It is the iPhone's wording of the Mac's hint "When checked, this feed follows the setting in Settings, Feeds; uncheck it to give the feed its own": a switch is on or off, not checked.
        InterfaceText.line("phoneFeedInfo.followsGlobalHint", "When on, this feed follows the setting in Settings, \(FeedSettingsWording.tabTitle); turn it off to give the feed its own")
    }
}
