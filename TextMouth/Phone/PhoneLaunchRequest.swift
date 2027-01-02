import Foundation
import os
import PDFKit
import TextMouthBase
import TextMouthParsers

// The whole of this file is compiled into debug builds only: each of its
// uses is inside `#if DEBUG`, so a release build holds neither the type nor its variable
// names, and no environment variable can steer it. The sandbox request is the
// runtime's (`TextMouthRuntime.uiTestSandboxVariable`, debug builds' alone too),
// which reads it at launch, below the app.
#if DEBUG

/// What a UI test, or a run in the iOS simulator, asks of the iPhone app at
/// launch through the app's environment, in debug builds only: to run with a
/// library of its own, to be sent a book as another app would send one, and to
/// export into a folder without the system's picker.
///
/// A UI test drives the app from a process of its own, and XCTest names its
/// configuration (`TextMouthRuntime.testConfigurationVariable`) only in a
/// process that hosts a test bundle, which the app a UI test drives does not.
/// So without asking, that app would use its real container's library, and
/// each test would find what the last one left there. With
/// `sandboxVariable`, `TextMouthRuntime` gives the launch what a hosted test
/// has: an empty library in a sandbox of its own, an empty preferences store
/// of its own (`TextMouthRuntime.sandboxedPreferences`), feeds that never
/// reach the network, and no joining of the system's media session.
///
/// With `openVariable`, the scene delegate hands the file to the life cycle
/// as if another app had sent it at a cold launch, so the book comes in the
/// way a person's would: held until the library starts, copied by the
/// import's copier, imported, and opened. The file is never moved or deleted:
/// the copier works from a copy, and the phone keeps every original
/// (`PhoneDefaults`).
///
/// With `feedEpisodeVariable`, the app's feed sessions answer one stand-in feed, and its two episodes with the file
/// named, instead of refusing every request (`PhoneUITestFeedStub`).
///
/// With `exportFolderVariable`, the Export sheet takes the folder named as the
/// folder its files go to, so that a UI test exports without the system's
/// folder picker, which no test can drive. The folder is used as it is: it
/// is made when the first file is written, and nothing in it is read.
///
/// With `speechModelVariable` set to "missing", the Transcribe Audio sheet meets a phone that can transcribe and
/// whose speech model is not downloaded, whatever the device running the test has (`PhoneTranscriptionHub`), so that
/// a UI test reads the sheet's lines and its Download button. Nothing downloads: the stand-in's download ends at once.
/// With `sizeSampleVariable` too, the same sheet holds just three plain SwiftUI rows for the size audit (FU61).
///
/// With `textDraftVariable`, the launch finds a text typed in New from Text
/// that never became a book, as one that iOS ended would (B106).
///
/// With `damagedIndexVariable`, the library starts with an index that can't be read, as a damaged one is (B98), so that
/// a UI test meets the recovery sheet at launch and makes its choices.
///
/// With `formattedWindowVariable`, the reader's formatted text shows more of a long chapter at once than it does for a
/// listener, so that VoiceOver is timed there (FR95).
///
/// With `scanVariable`, the pages of a scan are read as the text given, by no text recognition, and the book is taken for
/// one an older TextMouth read, so that a UI test meets the questions about a scan (FU98, B225).
///
/// With `keyboardVariable`, the launch takes a hardware keyboard to be connected, so that its menus and VoiceOver actions
/// name their keys (FR22). Without it, a sandboxed launch has none, whatever the simulator tells.
///
/// With `heldSearchVariable`, Search Library's searches go on until they are stopped, so that a UI test has the time to
/// stop one (FR123).
///
/// With `stillVariable`, the screen changes at once, without UIKit's animations, so that a UI test of what a screen holds
/// doesn't wait for each to end (TL93).
///
/// With `inboxVariable`, the folder named stands for the app's Inbox, where iOS puts what another app sends, so that a UI
/// test sees what becomes of a file whose import fails (B274).
///
/// From a Mac's shell, `xcrun simctl launch` passes each variable with the
/// prefix `SIMCTL_CHILD_`, as in `SIMCTL_CHILD_TEXTMOUTH_UI_TEST=1`.
enum PhoneLaunchRequest {
    /// Set to "1": the launch runs in a sandbox of its own, as a hosted test does
    /// (`TextMouthRuntime.uiTestSandboxVariable`, which the runtime reads at launch).
    static let sandboxVariable = TextMouthRuntime.uiTestSandboxVariable
    /// An absolute path: the file the launch is sent, as another app would send it.
    static let openVariable = "TEXTMOUTH_OPEN_AT_LAUNCH"
    /// An absolute path: the folder the Export sheet exports to, with no
    /// folder picker.
    static let exportFolderVariable = "TEXTMOUTH_EXPORT_TO"
    /// An absolute path: the audio file the stand-in feed server serves as each of its episodes
    /// (`PhoneUITestFeedStub`), so that a UI test subscribes, downloads, and plays without the network.
    static let feedEpisodeVariable = "TEXTMOUTH_UI_FEED_EPISODE"

    /// "missing": the Transcribe Audio sheet is shown a speech model that is not downloaded (DR27).
    static let speechModelVariable = "TEXTMOUTH_UI_SPEECH_MODEL"

    /// Whether `environment` asks for a missing speech model: a launch that asked for a sandbox and set
    /// `speechModelVariable` to exactly "missing", so no other launch ever meets the stand-in.
    static func scriptsAMissingSpeechModel(_ environment: [String: String]) -> Bool {
        runsInSandbox(environment) && environment[speechModelVariable] == "missing" // l10n: no (a launch variable's value)
    }

    /// The words of a Download button with no action in the size audit's sample.
    static let sizeSampleVariable = "TEXTMOUTH_UI_SIZE_SAMPLE"

    /// Only a sandbox using the stand-in speech model can replace the sheet's rows.
    static func sampleDownloadTitle(_ environment: [String: String]) -> String? {
        scriptsAMissingSpeechModel(environment) ? sandboxText(sizeSampleVariable, environment) : nil
    }

    /// Some text: the launch finds it left behind in New from Text, under the title "Left Behind" (B106).
    static let textDraftVariable = "TEXTMOUTH_UI_TEXT_DRAFT"

    /// The text `environment` leaves behind for the launch to find, or none. Only a launch that asked for a sandbox finds
    /// one, so no text ever joins a person's own.
    static func textLeftBehind(_ environment: [String: String]) -> TextDraft? {
        guard runsInSandbox(environment), let text = environment[textDraftVariable], !text.isEmpty else { return nil }
        return TextDraft(title: "Left Behind", author: "", text: text, folderPath: "", addsToReadingList: false) // l10n: no (a UI test's title)
    }

    /// A file name for the large archive question. No archive is opened.
    static let largeArchiveVariable = "TEXTMOUTH_UI_LARGE_ARCHIVE"

    /// Only a sandboxed launch may ask a question without an import.
    static func largeArchiveName(_ environment: [String: String]) -> String? {
        sandboxText(largeArchiveVariable, environment)
    }

    /// A book's title: the Library shows its audio being converted, which no import can bring about, since an import
    /// converts what it needs to itself (B146). Nothing is converted, and the card stays.
    static let conversionVariable = "TEXTMOUTH_UI_CONVERSION"

    /// The title of the book that `environment` shows being converted, or none.
    static func bookBeingConverted(_ environment: [String: String]) -> String? {
        sandboxText(conversionVariable, environment)
    }

    /// Name a book whose first save fails and whose retry succeeds, in a UI test alone.
    static func unsavedBook(_ environment: [String: String]) -> String? {
        sandboxText("TEXTMOUTH_UI_UNSAVED_BOOK", environment)
    }

    /// A sandboxed interface test may supply the OPML file in place of
    /// choosing it in Files. Leave the real picker in place for any other launch.
    static func opmlFile(_ environment: [String: String]) -> URL? {
        guard let path = sandboxText("TEXTMOUTH_UI_OPML", environment), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// A paste in the test sandbox always uses a private clipboard, empty
    /// unless the test supplied text. Nil leaves the system clipboard in use.
    static func webClipboard(_ environment: [String: String]) -> String? {
        guard runsInSandbox(environment) else { return nil }
        return environment["TEXTMOUTH_UI_WEB_CLIPBOARD"] ?? ""
    }

    /// What `environment` gives `variable`, for a launch that asked for a sandbox; none when it is empty.
    private static func sandboxText(_ variable: String, _ environment: [String: String]) -> String? {
        guard runsInSandbox(environment), let text = environment[variable], !text.isEmpty else { return nil }
        return text
    }

    /// "1": the library starts with an index that can't be read.
    static let damagedIndexVariable = "TEXTMOUTH_UI_DAMAGED_INDEX"

    /// Puts an index that can't be read at `index`, where the library is about to look, when `environment` asks for one
    /// and for a sandbox: no launch of a person's ever comes near their library. Were it not written, the launch would
    /// show no recovery sheet, which is what the UI test waits for.
    static func damageIndex(at index: URL, _ environment: [String: String]) {
        guard runsInSandbox(environment), environment[damagedIndexVariable] == "1" else { return }
        try? FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{".utf8).write(to: index)
    }

    /// "1": the launch takes a hardware keyboard to be connected (FR22).
    static let keyboardVariable = "TEXTMOUTH_UI_KEYBOARD"

    /// Whether `environment` asks for a connected keyboard, in a sandbox alone.
    static func hasAKeyboard(_ environment: [String: String]) -> Bool {
        runsInSandbox(environment) && environment[keyboardVariable] == "1"
    }

    /// "1": a search of Search Library lists what it finds and goes on until it is stopped (FR123).
    static let heldSearchVariable = "TEXTMOUTH_UI_HELD_SEARCH"

    /// Whether `environment` asks for searches that go on, in a sandbox alone.
    static func holdsSearches(_ environment: [String: String]) -> Bool {
        runsInSandbox(environment) && environment[heldSearchVariable] == "1"
    }

    /// "1": the screen changes without animations (TL93).
    static let stillVariable = "TEXTMOUTH_UI_STILL"

    /// Whether `environment` asks for a screen without animations, in a sandbox alone.
    static func keepsTheScreenStill(_ environment: [String: String]) -> Bool {
        runsInSandbox(environment) && environment[stillVariable] == "1"
    }

    /// The case name of the section where a test starts reading Settings (TL93). The heading can change
    /// language while the test is running, so it cannot identify the section.
    static let settingsVariable = "TEXTMOUTH_UI_SETTINGS_SECTION"

    /// Only a sandbox with a known section may start partway down the form. A plain launch starts at the top.
    static func settingsSection(_ environment: [String: String]) -> PhoneSettingsSection? {
        guard let name = sandboxText(settingsVariable, environment) else { return nil }
        return PhoneSettingsSection.allCases.first { String(describing: $0) == name }
    }

    /// An absolute path: the folder that stands for the app's Inbox (B274).
    static let inboxVariable = "TEXTMOUTH_UI_INBOX"

    /// The folder `environment` gives in place of the Inbox, in a sandbox alone. TextMouth removes files from it.
    static func inbox(_ environment: [String: String]) -> URL? {
        guard let path = sandboxText(inboxVariable, environment), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// A whole number: the most of a chapter the formatted text shows at once, in place of a listener's 200,000 characters,
    /// so that an interface test can time VoiceOver in a longer page (FR95).
    static let formattedWindowVariable = "TEXTMOUTH_UI_FORMATTED_WINDOW"

    /// The length `environment` gives the formatted text's page, in a sandbox alone; nil without one.
    static func formattedWindow(_ environment: [String: String]) -> Int? {
        sandboxText(formattedWindowVariable, environment).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// An absolute path: a file to open as a temporary book once the first screen shows (FR131). It is the interface
    /// tests' way in, until a listener has ways of their own.
    static let temporaryBookVariable = "TEXTMOUTH_UI_TEMPORARY_BOOK"

    /// The file `environment` has opened as a temporary book, in a sandbox alone; nil without one.
    static func temporaryBook(_ environment: [String: String]) -> URL? {
        guard let path = sandboxText(temporaryBookVariable, environment), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: false)
    }

    /// Some text: what each page of a scan is read as the first time (`PhoneUITestRecognizer`).
    static let scanVariable = "TEXTMOUTH_UI_SCAN"

    /// The text `environment` has a scan's pages read as, in a sandbox alone; nil without one.
    static func scanText(_ environment: [String: String]) -> String? {
        sandboxText(scanVariable, environment)
    }

    /// Whether `environment` asks for a sandbox, as the runtime decides it at
    /// launch (`TextMouthRuntime.asksForUITestSandbox(_:)`): only the exact
    /// value "1", so an empty or mistyped value leaves the app as it is.
    static func runsInSandbox(_ environment: [String: String]) -> Bool {
        TextMouthRuntime.asksForUITestSandbox(environment)
    }

    #if os(iOS) && targetEnvironment(simulator)
    /// The interface test gives this launch an empty temporary folder.
    /// Record one file per sheet action with its route and whether UIKit
    /// kept the opening shortcut's flags after the shortcut was released.
    /// No field contents, key history or screen names pass to the test.
    static func recordSheetEscape(afterDispatch: Bool, carriedFlags: Bool, in environment: [String: String]) {
        guard let folder = noteFolder("TEXTMOUTH_UI_SHEET_ESCAPES", environment) else { return }
        let route = afterDispatch ? "application" : "window" // l10n: no (test diagnostic)
        let result = carriedFlags ? route + " after shortcut release" : route // l10n: no (test diagnostic)
        note(result, in: folder)
    }

    /// An absolute path: an empty folder that takes a note of what each key
    /// going down met in the app (`MagicTapWindow.noteKey(_:to:)`), so that
    /// an interface test whose key did nothing can say why (B168).
    static let keysVariable = "TEXTMOUTH_UI_KEYS"

    /// An absolute path: an empty folder that takes each line of the app's
    /// log as it is written, so that an interface test can set the app's own
    /// account, such as where VoiceOver landed, beside its own (FR95).
    static let logVariable = "TEXTMOUTH_UI_LOG"

    /// The folder this launch copies its log to, or none, read once: every
    /// line of the log asks.
    private static let logFolder = noteFolder(logVariable, ProcessInfo.processInfo.environment)

    /// Copies `line` of the log to this launch's folder, the seconds since
    /// 1970 in front, which the test's own clock shares.
    static func copyLogLine(_ line: String) {
        guard let logFolder else { return }
        note(String(format: "%.3f %@", Date().timeIntervalSince1970, line), in: logFolder)
    }

    /// The folder `variable` names for a test's notes, or none. Only a
    /// sandboxed launch writes any, and only to an absolute path.
    static func noteFolder(_ variable: String, _ environment: [String: String]) -> URL? {
        guard runsInSandbox(environment), let path = environment[variable], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Adds a file of its own to `folder`, holding `text`.
    static func note(_ text: String, in folder: URL) {
        try? Data(text.utf8).write(to: folder.appendingPathComponent(UUID().uuidString), options: .withoutOverwriting)
    }
    #endif

    /// The file `environment` sends, or none. Only an absolute path counts: a
    /// relative one would be read against a working folder the launch doesn't
    /// choose.
    static func filesToOpen(_ environment: [String: String]) -> [URL] {
        guard let path = environment[openVariable], path.hasPrefix("/") else { return [] }
        return [URL(fileURLWithPath: path)]
    }

    /// The episode file `environment` names for the stand-in feed server, or none. Only an absolute path counts, as for
    /// `filesToOpen(_:)`.
    static func feedEpisodeFile(_ environment: [String: String]) -> URL? {
        guard let path = environment[feedEpisodeVariable], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The folder `environment` names for exports, or none. Only an absolute
    /// path counts, as for `filesToOpen(_:)`.
    static func exportFolder(_ environment: [String: String]) -> URL? {
        guard let path = environment[exportFolderVariable], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// Stands in for text recognition in a UI test's launch (`PhoneLaunchRequest.scanVariable`): reads each page of a scan as
/// `words` the first time, and as the first word alone from then on, so that a scan read again comes back poorer (B225).
final class PhoneUITestRecognizer: PDFPageTextRecognizer {
    private let words: String
    /// The pages read so far, by their place in the document.
    private let read = OSAllocatedUnfairLock(initialState: Set<Int>())

    init(words: String) {
        self.words = words
    }

    func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
        let index = page.document?.index(for: page) ?? 0
        let isFirst = read.withLock { $0.insert(index).inserted }
        return [PDFRecognizedLine(text: isFirst ? words : String(words.prefix { $0 != " " }), bounds: region)]
    }
}

#endif
