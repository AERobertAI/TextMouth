import Foundation

/// The version people see and logs record: the marketing version with a
/// hotfix's letter after it ("0.6.0A"). The letter cannot ride in
/// `CFBundleShortVersionString`, which Apple requires to be up to three
/// period-separated integers (Apple's Information Property List reference), so
/// it is its own Info.plist key, `TextMouthVersionSuffix`
/// (`TEXTMOUTH_VERSION_SUFFIX` in project.yml, empty except in a hotfix).
/// Every place of TextMouth's own that shows, logs, or stores the version
/// goes through here (`BuildIdentity.version`). The Mac's About window is
/// macOS's own and shows `CFBundleShortVersionString`, without the letter.
///
/// Nothing compares this version: what a later TextMouth wrote is told by
/// each file's format number, and a cache by its producer's whole line. A
/// comparison of versions, should one come, compares the marketing version
/// alone, never this text.
package enum AppVersion {
    /// The Info.plist key that carries a hotfix's letter.
    package static let suffixKey = "TextMouthVersionSuffix"

    /// Whether `suffix` is a hotfix's letter: one capital letter, A to Z, the
    /// only suffix `Scripts/set-version.sh --hotfix` writes.
    package static func isHotfixLetter(_ suffix: String) -> Bool {
        suffix.unicodeScalars.count == 1 && suffix.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) }
    }

    /// `marketing` and `suffix` joined: "0.6.0" and "A" make "0.6.0A", and an
    /// empty suffix leaves "0.6.0".
    package static func displayed(marketing: String, suffix: String) -> String {
        marketing + suffix
    }

    /// The displayed version of the app whose Info.plist entries are `info`,
    /// or nil when the entries name no marketing version. A suffix that is
    /// missing, empty, or an unexpanded `$(...)` build setting is no suffix,
    /// and neither is anything but a hotfix's letter (`isHotfixLetter`): the
    /// version is one word in a log line, a sync device's record, and the
    /// feeds' User-Agent header, where a space or a line break set by hand in
    /// the build setting would break the line or the request.
    package static func displayed(info: [String: Any]) -> String? {
        guard let marketing = BuildIdentity.normalized(info["CFBundleShortVersionString"]) else { return nil }
        let suffix = BuildIdentity.normalized(info[suffixKey]).flatMap { isHotfixLetter($0) ? $0 : nil } ?? ""
        return displayed(marketing: marketing, suffix: suffix)
    }
}

/// Immutable provenance embedded in each app bundle. Startup diagnostics use
/// this instead of file modification dates, which can change during copying.
package struct BuildIdentity: Equatable {
    package let version: String
    package let buildNumber: String
    package let gitCommit: String
    package let buildDate: String
    package let configuration: String
    package let executablePath: String

    /// Reads build metadata from an arbitrary dictionary for deterministic
    /// tests and from Bundle.main in production.
    package init(info: [String: Any], executablePath: String?) {
        version = AppVersion.displayed(info: info) ?? "unknown"
        buildNumber = Self.normalized(info["CFBundleVersion"]) ?? "unknown"
        gitCommit = Self.normalized(info["TextMouthGitCommit"]) ?? "unknown"
        buildDate = Self.normalized(info["TextMouthBuildDate"]) ?? "unknown"
        configuration = Self.normalized(info["TextMouthBuildConfiguration"]) ?? "unknown"
        self.executablePath = executablePath ?? "unknown"
    }

    package static var current: BuildIdentity {
        BuildIdentity(
            info: Bundle.main.infoDictionary ?? [:],
            executablePath: Bundle.main.executableURL?.path
        )
    }

    /// This build as the caches this Mac keeps of a book's reading text name
    /// their producer (`ReadingTextCache`, `LibrarySearchTextStore`): its
    /// version, build number, commit, and date, so a file another build
    /// wrote is never read. A development build carries no commit or date
    /// ("unknown"), so those caches also key on what the build's parser
    /// reads, where they need it.
    package var cacheProducer: String {
        "app \(version) build \(buildNumber) commit \(gitCommit) built \(buildDate)" // l10n: no (cache key written to disk, never shown)
    }

    /// A single searchable line keeps support log collection screen-reader
    /// friendly and avoids requiring bundle inspection.
    package var diagnosticLine: String {
        "BUILD_IDENTITY "
            + "version=\(version) build=\(buildNumber) configuration=\(configuration) "
            + "commit=\(gitCommit) builtAt=\(buildDate) executable=\(executablePath)"
    }

    /// Treats unresolved Xcode substitutions as missing rather than logging a
    /// misleading literal such as "$(TEXTMOUTH_GIT_COMMIT)".
    fileprivate static func normalized(_ value: Any?) -> String? {
        guard let string = value as? String,
              !string.isEmpty,
              !string.contains("$(") else {
            return nil
        }
        return string
    }
}

