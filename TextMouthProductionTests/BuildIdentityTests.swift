import XCTest
@testable import TextMouth
@testable import TextMouthBase

final class BuildIdentityTests: XCTestCase {
    func testIdentityReadsEveryEmbeddedBuildField() {
        let identity = BuildIdentity(
            info: [
                "CFBundleShortVersionString": "0.1.2",
                "CFBundleVersion": "20260730130000",
                "TextMouthGitCommit": "abc1234",
                "TextMouthBuildDate": "2026-07-30T17:00:00Z",
                "TextMouthBuildConfiguration": "Release",
            ],
            executablePath: "/workspace/build/TextMouth.app/Contents/MacOS/TextMouth"
        )

        XCTAssertEqual(identity.version, "0.1.2")
        XCTAssertEqual(identity.buildNumber, "20260730130000")
        XCTAssertEqual(identity.gitCommit, "abc1234")
        XCTAssertEqual(identity.buildDate, "2026-07-30T17:00:00Z")
        XCTAssertEqual(identity.configuration, "Release")
        XCTAssertEqual(
            identity.executablePath,
            "/workspace/build/TextMouth.app/Contents/MacOS/TextMouth"
        )
    }

    func testIdentityRejectsUnexpandedBuildSettings() {
        let identity = BuildIdentity(
            info: [
                "TextMouthGitCommit": "$(TEXTMOUTH_GIT_COMMIT)",
                "TextMouthBuildDate": "$(TEXTMOUTH_BUILD_DATE)",
            ],
            executablePath: nil
        )

        XCTAssertEqual(identity.gitCommit, "unknown")
        XCTAssertEqual(identity.buildDate, "unknown")
        XCTAssertEqual(identity.executablePath, "unknown")
    }

    func testDiagnosticLineContainsFieldsNeededToDetectStaleProcess() {
        let identity = BuildIdentity(
            info: [
                "CFBundleShortVersionString": "0.1.2",
                "CFBundleVersion": "42",
                "TextMouthGitCommit": "deadbee",
                "TextMouthBuildDate": "2026-07-30T17:00:00Z",
                "TextMouthBuildConfiguration": "Debug",
            ],
            executablePath: "/Applications/TextMouth.app/Contents/MacOS/TextMouth"
        )

        XCTAssertTrue(identity.diagnosticLine.contains("version=0.1.2"))
        XCTAssertTrue(identity.diagnosticLine.contains("build=42"))
        XCTAssertTrue(identity.diagnosticLine.contains("configuration=Debug"))
        XCTAssertTrue(identity.diagnosticLine.contains("commit=deadbee"))
        XCTAssertTrue(identity.diagnosticLine.contains("builtAt=2026-07-30T17:00:00Z"))
        XCTAssertTrue(identity.diagnosticLine.contains("executable=/Applications/TextMouth.app"))
    }

    /// The helper joins the marketing version and a hotfix's letter, and an
    /// empty suffix changes nothing.
    func testAppVersionJoinsTheHotfixLetter() {
        XCTAssertEqual(AppVersion.displayed(marketing: "0.6.0", suffix: ""), "0.6.0")
        XCTAssertEqual(AppVersion.displayed(marketing: "0.6.0", suffix: "A"), "0.6.0A")
    }

    /// The suffix comes from `TextMouthVersionSuffix`; a missing, empty, or
    /// unexpanded one is no suffix, and no marketing version gives no version.
    func testAppVersionReadsTheSuffixKeyFromInfo() {
        let marketing = "CFBundleShortVersionString"
        XCTAssertEqual(AppVersion.displayed(info: [marketing: "0.6.0", AppVersion.suffixKey: "A"]), "0.6.0A")
        XCTAssertEqual(AppVersion.displayed(info: [marketing: "0.6.0", AppVersion.suffixKey: ""]), "0.6.0")
        XCTAssertEqual(AppVersion.displayed(info: [marketing: "0.6.0"]), "0.6.0")
        XCTAssertEqual(
            AppVersion.displayed(info: [marketing: "0.6.0", AppVersion.suffixKey: "$(TEXTMOUTH_VERSION_SUFFIX)"]),
            "0.6.0"
        )
        XCTAssertNil(AppVersion.displayed(info: [AppVersion.suffixKey: "A"]))
    }

    /// Only a hotfix's letter, one capital letter from A to Z, is a suffix,
    /// as `set-version.sh --hotfix` writes it. Anything else a build setting
    /// set by hand could hold (a space, a line break, more than a letter)
    /// leaves the marketing version alone, so the version stays one word in
    /// the log line and in the feeds' User-Agent header.
    func testAppVersionTakesOnlyAHotfixLetterAsItsSuffix() {
        let marketing = "CFBundleShortVersionString"
        for letter in ["A", "B", "Z"] {
            XCTAssertTrue(AppVersion.isHotfixLetter(letter), letter)
            XCTAssertEqual(AppVersion.displayed(info: [marketing: "0.6.0", AppVersion.suffixKey: letter]), "0.6.0" + letter)
        }
        for other in ["a", "AB", " A", "A ", "A\n", "\r\nX-Injected: 1", "1", "-rc1", "\u{C0}", "\u{0410}", "A\u{301}"] {
            XCTAssertFalse(AppVersion.isHotfixLetter(other), other.debugDescription)
            XCTAssertEqual(
                AppVersion.displayed(info: [marketing: "0.6.0", AppVersion.suffixKey: other]),
                "0.6.0",
                other.debugDescription
            )
        }
        // The identity and its log line follow.
        let identity = BuildIdentity(
            info: [marketing: "0.6.0", AppVersion.suffixKey: "A build=7", "CFBundleVersion": "9"],
            executablePath: nil
        )
        XCTAssertEqual(identity.version, "0.6.0")
        XCTAssertTrue(identity.diagnosticLine.contains("version=0.6.0 build=9"))
    }

    /// The build identity's version, which the logs' BUILD_IDENTITY line and
    /// the iPhone's Settings show, carries the letter.
    func testIdentityVersionAndDiagnosticLineCarryTheHotfixLetter() {
        let identity = BuildIdentity(
            info: ["CFBundleShortVersionString": "0.6.0", AppVersion.suffixKey: "A", "CFBundleVersion": "9"],
            executablePath: nil
        )
        XCTAssertEqual(identity.version, "0.6.0A")
        XCTAssertTrue(identity.diagnosticLine.contains("version=0.6.0A build=9"))
    }

    /// The running app's Info.plist (the Mac's or the iPhone's, whichever hosts
    /// the tests) carries the suffix key, a string expanded from the build
    /// setting project.yml declares: empty in a normal version, so the
    /// displayed version is the marketing version alone. A key that was
    /// missing or left as "$(TEXTMOUTH_VERSION_SUFFIX)" would show here.
    func testTheHostInfoPlistCarriesAnExpandedSuffixKey() throws {
        let suffix = try XCTUnwrap(Bundle.main.infoDictionary?[AppVersion.suffixKey] as? String)
        XCTAssertFalse(suffix.contains("$("), "the build setting was not expanded: \(suffix)")
        XCTAssertEqual(AppVersion.displayed(info: Bundle.main.infoDictionary ?? [:]), BuildIdentity.current.version)
    }

    /// Launch records the build in the debug log as an event, written with
    /// tracing off, exactly as `diagnosticLine` spells it: its tag first
    /// after the timestamp, and no trace marker. A fresh commit value tells
    /// this line from the one the test host's own launch wrote.
    @MainActor
    func testLaunchRecordsTheBuildAsADebugLogEvent() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        setAppTracing(false)
        let identity = BuildIdentity(
            info: ["CFBundleShortVersionString": "0.1.2", "TextMouthGitCommit": UUID().uuidString],
            executablePath: "/Applications/TextMouth.app/Contents/MacOS/TextMouth"
        )

        let lines = logLines(in: .debug) { AppDelegate.logBuildIdentity(identity) }
            .filter { $0.contains(identity.gitCommit) }
            .compactMap { line in line.range(of: ": ").map { String(line[$0.upperBound...]) } }

        XCTAssertEqual(lines, [identity.diagnosticLine])
    }
}

