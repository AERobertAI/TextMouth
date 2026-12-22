import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Edit Rules… of the iPhone's Clean Up sheet (FR96): the editor opens on
/// TextMouth's own rules file until the user has a copy, Save makes the copy
/// that every cleanup then uses, a text that can't be used is refused with why
/// and never written, and saving an emptied text removes the copy.
///
/// The editing is shared code, so these run in the Mac's test host. Every file
/// is in a folder of the test's own.
@MainActor
final class PhoneCleanupRulesEditingTests: XCTestCase {
    /// Where a test's copy of the rules goes, in a folder of its own.
    private func makeCopyPlace() throws -> URL {
        try makeSandboxDirectory("Phone Cleanup Rules").appendingPathComponent(TranscriptCleanupRuleFile.fileName)
    }

    /// The document the editor would show for the copy at `url`.
    private func open(_ url: URL) async throws -> PhoneFileEditorDocument {
        try await PhoneCleanupRulesEditing.open(at: url).get()
    }

    /// Why nothing opens for the copy at `url`, read through `reader`; nil when it opens.
    private func refusal(
        at url: URL,
        reader: @escaping @Sendable (URL) throws -> Data = SavedFile.readWithoutDownloading
    ) async -> String? {
        switch await PhoneCleanupRulesEditing.open(at: url, reader: reader) {
        case .success: return nil
        case .failure(let refusal): return refusal.message
        }
    }

    /// A copy with one rule, as a person types it, in two lines.
    private static let oneRule = """
    {"version": 2, "date": "2026-12-21",
     "rules": [{"pattern": "breakwater", "replacement": "pier"}]}
    """

    /// Without a copy the editor shows TextMouth's own file, and nothing is
    /// written until Save, which makes the copy every cleanup then uses.
    func testTheFirstSaveMakesTheCopy() async throws {
        let url = try makeCopyPlace()
        let builtIn = try XCTUnwrap(TranscriptCleanupRuleFile.builtInBytes())

        let document = try await open(url)

        XCTAssertEqual(document.kind, .cleanupRules)
        XCTAssertEqual(document.title, "Cleanup Rules")
        XCTAssertEqual(document.text, String(decoding: builtIn, as: UTF8.self))
        XCTAssertNil(document.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "a copy was made before Save")

        let outcome = await document.save(Self.oneRule)

        XCTAssertEqual(outcome, .saved(announcement: nil))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), Self.oneRule)
        let lookup = TranscriptCleanupRuleFile.load(userCopyAt: url)
        XCTAssertEqual(lookup.source, .user)
        XCTAssertEqual(lookup.rules.rules.map(\.pattern), ["breakwater"])
        let again = try await open(url)
        XCTAssertEqual(again.text, Self.oneRule)
    }

    /// A text that can't be used is refused with what is wrong with it and the
    /// line it is on (FR116), when one line is at fault, and the copy stays as
    /// it was.
    func testATextThatIsNoRulesIsRefusedAndNotWritten() async throws {
        let url = try makeCopyPlace()
        try Data(Self.oneRule.utf8).write(to: url)
        let document = try await open(url)

        let notJSON = await document.save(Self.oneRule + "\n}")
        let emptyPattern = await document.save(Self.oneRule.replacingOccurrences(of: "breakwater", with: ""))
        let noRules = await document.save(#"{"version": 2, "date": "2026-12-21"}"#)

        XCTAssertEqual(notJSON, .refused("Couldn't save your rules file because of line 3: it is not valid JSON."))
        XCTAssertEqual(emptyPattern, .refused("Couldn't save your rules file because of line 2: rules[0].pattern is empty."))
        XCTAssertEqual(noRules, .refused("Couldn't save your rules file: rules is missing."))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), Self.oneRule)
    }

    /// Saving an emptied text removes the copy, so TextMouth's own rules are
    /// used again; with no copy there is nothing to remove.
    func testAnEmptiedTextGoesBackToTextMouthsOwnRules() async throws {
        let url = try makeCopyPlace()
        try Data(Self.oneRule.utf8).write(to: url)
        let document = try await open(url)

        let emptied = await document.save(" \n")

        XCTAssertEqual(emptied, .saved(announcement: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the copy is still there")
        XCTAssertEqual(TranscriptCleanupRuleFile.load(userCopyAt: url).source, .builtIn)
        let emptiedAgain = await document.save("")
        XCTAssertEqual(emptiedAgain, .saved(announcement: nil))
    }

    /// A copy that can't be used opens as it is, to be mended, with the sheet's
    /// words for what is wrong with it, and where.
    func testACopyThatCantBeUsedOpensToBeMended() async throws {
        let url = try makeCopyPlace()
        let unclosed = "{\n  \"version\": 2,\n"
        try Data(unclosed.utf8).write(to: url)

        let document = try await open(url)

        XCTAssertEqual(document.text, unclosed)
        XCTAssertEqual(
            document.notice,
            "Your rules file can't be used because of line 2: it is not valid JSON. TextMouth keeps it and a copy, "
                + "and uses its own rules until you correct it."
        )
    }

    /// While the library's folder is unavailable a copy there looks like none,
    /// so nothing opens, and an editor opened before it went neither writes nor
    /// removes the copy.
    func testTheCopyIsLeftAloneWhileTheLibraryIsUnavailable() async throws {
        let root = try makeCurrentDataDirectory("Cleanup Rules Away")
        let url = TextMouthPaths.transcriptCleanupRulesFile
        try Data(Self.oneRule.utf8).write(to: url)
        let document = try await open(url)
        DataDirectoryGate.close(root)

        let saved = await document.save(Self.oneRule.replacingOccurrences(of: "pier", with: "jetty"))
        let emptied = await document.save("")
        let unopened = await refusal(at: url)

        let reason = DataDirectoryUnavailableError(root: TextMouthPaths.root).localizedDescription
        XCTAssertEqual(saved, .refused("Couldn't save your rules file: " + reason))
        XCTAssertEqual(emptied, saved)
        XCTAssertEqual(unopened, "The library isn't available, so the rules can't be opened now.")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), Self.oneRule)
    }

    /// A copy that can't be shown is refused with why, and one that can't be
    /// written says so and keeps the editor open.
    func testWhatCantBeReadOrWrittenSaysWhy() async throws {
        let url = try makeCopyPlace()
        let inCloud = await refusal(at: url) { _ in throw LocalBookFiles.downloadRefusal }
        XCTAssertEqual(inCloud, TranscriptCleanupWording.userCopyInCloud)
        try Data([0xFF, 0xFE, 0x41]).write(to: url)
        let notText = await refusal(at: url)
        XCTAssertEqual(
            notText,
            "Your rules file can't be used: it is not UTF-8 text. TextMouth keeps it and a copy, and uses its own rules "
                + "until you correct it."
        )
        try Data(repeating: UInt8(ascii: " "), count: PhoneFileEditorLimits.largestTextBytes + 1).write(to: url)
        let tooLarge = await refusal(at: url)
        XCTAssertEqual(tooLarge?.hasPrefix("It is "), true, tooLarge ?? "it opened")

        // A folder in the copy's place can be neither read nor written over.
        try FileManager.default.removeItem(at: url)
        let document = try await open(url)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Held"), withIntermediateDirectories: true)
        let unreadable = await refusal(at: url)
        XCTAssertNotNil(unreadable)
        guard case .refused(let reason) = await document.save(Self.oneRule) else { return XCTFail("a save over a folder was taken") }
        XCTAssertTrue(reason.hasPrefix("Couldn't save your rules file: "), reason)
    }
}
