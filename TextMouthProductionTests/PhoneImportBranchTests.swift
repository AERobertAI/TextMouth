import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The import's iOS branches in shared code, read from the source, since the
/// Mac never compiles them and nothing can run on iOS tonight: each refusal
/// sits where the Mac would start a helper the phone lacks, each soft
/// announcement is iOS's alone, and the Mac's own lines are still there.
final class PhoneImportBranchTests: XCTestCase {

    // MARK: - Refusals

    /// A phone refusal already names the file. Ordinary errors on either
    /// device still need both the step and the file's name.
    func testAFailureAroundARefusalSaysTheRefusal() {
        let failure = ImportFailure(fileName: "Notes.doc", step: .readingSource, underlying: PhoneImportRefusal.indexFile)
        #if os(iOS)
        let advice = PhoneImportWording.indexFileRefusal("Notes")
        XCTAssertEqual(failure.reason, advice)
        XCTAssertEqual(failure.errorDescription, advice)
        #else
        let reason = "Reading the file failed: " + PhoneImportWording.indexFileRefusal(nil)
        XCTAssertEqual(failure.reason, reason)
        XCTAssertEqual(failure.errorDescription, "Could not import “Notes.doc”. " + reason)
        #endif
    }

    /// A copy-protected file is told on iOS in both of the conversion's
    /// paths, a folder's tracks and a single file, before any conversion
    /// starts.
    func testACopyProtectedFileIsToldBeforeItsConversion() throws {
        let source = try Self.source("Services/FileImportService+AudioConversion.swift")
        for (refusal, conversion) in [
            ("try PhoneImportRefusal.refuseConversion(of: sources)", "convertTracks(sources,"),
            ("try PhoneImportRefusal.refuseConversion(of: needed)", "convertTracks([bookURL],"),
        ] {
            let refused = try XCTUnwrap(source.range(of: refusal), "\(refusal) is gone")
            let converted = try XCTUnwrap(source.range(of: conversion), "\(conversion) moved")
            XCTAssertLessThan(refused.lowerBound, converted.lowerBound, "\(refusal) comes after the conversion")
            XCTAssertTrue(Self.isInsideIOSBranch(refused, of: source), "\(refusal) is outside #if os(iOS)")
        }
    }

    /// The iPhone refuses no file for its audio format before the conversion
    /// (FMT55): the refusal throws for a copy-protected file alone, and
    /// names no format, no kind, and no reader. The one refusal left is
    /// thrown from the conversion itself, inside `#if os(iOS)`, for sound
    /// only Apple's converter decodes, in a file of a format the Mac hands
    /// to it.
    func testNoAudioFormatIsRefusedOnThePhone() throws {
        let refusal = try Self.source("Phone/PhoneImportRefusal+App.swift")
        let body = try XCTUnwrap(refusal.range(of: "static func refuseConversion(of sources: [URL]) throws {"), "refuseConversion moved")
        let statements = refusal[body.upperBound...].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
        XCTAssertEqual(statements, [
            "if sources.contains(where: { FFmpegAudioConverter.isCopyProtected($0, container: FFmpegContainer.of(fileAt: $0)) }) {",
            "throw FFmpegAudioConverter.Failure.copyProtected",
            "}", "}", "}",
        ], "the refusal before a conversion refuses more than a copy-protected file")
        let cases = try Self.source("Phone/Parsers/PhoneImportRefusal.swift")
        XCTAssertFalse(cases.contains("case convertedAudio"), "a refusal is still a format's")
        let converter = try Self.source("Services/FFmpegAudioConverter.swift")
        let thrown = try XCTUnwrap(
            converter.range(of: "return PhoneImportRefusal.undecodedSound(fileName: source.lastPathComponent)"),
            "the refusal of undecoded sound is gone")
        XCTAssertTrue(Self.isInsideIOSBranch(thrown, of: converter), "the Mac could throw the phone's refusal")
        let condition = "if case .soundNotDecoded? = error as? Failure, container.isAppleConverted {"
        XCTAssertTrue(converter.contains(condition), "the refusal is no longer for the afconvert formats' undecoded sound alone")
        XCTAssertEqual(converter.components(separatedBy: "PhoneImportRefusal.undecodedSound(").count - 1, 1)
    }

    /// A conversion by TextMouth's own readers asks the memory floor before
    /// each block on the iPhone alone (`OwnAudioMemoryWatch`); the Mac's
    /// check is nothing, and the one writer FFmpeg's import shares
    /// (`writeBlocks`) is not changed. The watch itself is tested on the
    /// iPhone (`OwnAudioMemoryWatchTests`).
    func testTheOwnReadersAskTheMemoryFloorBeforeEachBlockOnThePhoneOnly() throws {
        let source = try Self.source("Services/OwnAudioConverter.swift")
        let branch = try Self.iOSBranch(after: "var decoder = try format.decoder(of: bytes, companion: companionBytes(of: source))", in: source)
        XCTAssertTrue(branch.contains("let beforeEachBlock = OwnAudioMemoryWatch(fileName: name).check"))
        XCTAssertTrue(source.contains("#else\n            let beforeEachBlock: () throws -> Void = {}\n            #endif"))
        XCTAssertTrue(source.contains("try beforeEachBlock()\n            return try decoder.nextBlock()"))
        let writer = try XCTUnwrap(source.range(of: "static func writeBlocks("), "writeBlocks moved")
        let tags = try XCTUnwrap(source.range(of: "// MARK: - Tags"), "the Tags section moved")
        XCTAssertFalse(source[writer.lowerBound..<tags.lowerBound].contains("OwnAudioMemoryWatch"), "the shared writer asks the floor")
        let watch = try Self.source("Platform/iOS/Services/OwnAudioMemoryWatch+iOS.swift")
        XCTAssertTrue(watch.contains("memory.leftWhenCrossed()"), "the watch does not ask the one floor")
        XCTAssertTrue(watch.contains("ImportAudioConverter.Failure.killed("))
    }

    /// A book of several tracks leaves out what only ffmpeg reads and can't
    /// be converted (review9 finding 2) by one shared line on both platforms,
    /// asking the FFmpeg tool where its session runs (the iPhone's is in the
    /// app since FMT54, so it converts what the Mac converts), before the
    /// iPhone refuses the rest of its converted audio; and the iPhone's words
    /// for a track left out for want of FFmpeg are gone with the refusal.
    func testWhatOnlyFFmpegReadsIsLeftOutBeforeTheRefusal() throws {
        let source = try Self.source("Services/FileImportService+AudioConversion.swift")
        let leftOut = try XCTUnwrap(
            source.range(of: "try leavingOutWhatOnlyFFmpegReads(found, from: bookURL) { FFmpegAudioConverter.tool.locate() }"))
        let refused = try XCTUnwrap(source.range(of: "try PhoneImportRefusal.refuseConversion(of: sources)"))
        XCTAssertLessThan(leftOut.lowerBound, refused.lowerBound)
        XCTAssertFalse(Self.isInsideIOSBranch(leftOut, of: source), "the leaving out is the iPhone's alone")
        XCTAssertEqual(source.components(separatedBy: "leavingOutWhatOnlyFFmpegReads(found").count - 1, 1,
                       "the leaving out is not one line for both platforms")
        XCTAssertFalse(source.contains("PhoneImportWording.ffmpeg"), "the iPhone still has words of its own for FFmpeg's files")
    }

    /// A braille book is read on iOS as on the Mac (DR34): the braille
    /// reader's one iPhone branch refuses only a book that needs one of a
    /// Mac's own tables, which the iPhone lacks (the review of November 16,
    /// finding 5), and does nothing else; no refusal is braille's own; and
    /// the translator's iPhone branch translates in the app's own process.
    func testABrailleBookIsReadOnThePhoneAsOnTheMac() throws {
        let reader = try Self.source("Parsers/BrailleBookReader.swift")
        XCTAssertEqual(reader.components(separatedBy: "#if os(iOS)").count - 1, 1, "the braille reader reads otherwise on the phone")
        let branch = try Self.iOSBranch(after: "static func markdown(", in: reader)
        let statements = branch.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
        XCTAssertEqual(
            statements, ["try PhoneImportRefusal.refuseMacBrailleTable(table)"],
            "the braille reader refuses more than a Mac's own table on the phone"
        )
        let refusals = try Self.source("Phone/Parsers/PhoneImportRefusal.swift")
        XCTAssertFalse(refusals.contains("case braille"), "a refusal is still braille's")
        let translator = try Self.source("Services/BrailleTranslator.swift")
        // The call, whatever is passed after the texts: BrailleLibraryTests checks on the iPhone what comes of it.
        let inProcess = try XCTUnwrap(
            translator.range(of: "return try translateInProcess(texts,"), "the translator's iPhone branch is gone"
        )
        XCTAssertTrue(Self.isInsideIOSBranch(inProcess, of: translator), "the in-process translation is outside #if os(iOS)")
    }

    // MARK: - What an Import Says

    /// What an import says unasked, a batch's quarters and how it ended, waits
    /// for the speech under way: explicitly low on iOS, medium on the
    /// Mac. Both now queue on iOS. On iOS a quarter is said only
    /// while no book plays, and an import's end however short the import was.
    func testAnImportSpeaksSoftlyOnThePhone() throws {
        let source = try Self.source("ViewModels/ImportProgress.swift")
        let phonePriority = try Self.iOSBranch(after: "/// How urgent what an import says unasked is", in: source)
        XCTAssertTrue(phonePriority.contains("static let unaskedPriority = NSAccessibilityPriorityLevel.low"))
        let quarterStart = "guard quarters.reach(done, of: total) != nil, !state.isCancelling, hasRunLong(at: date), let subject else { return }"
        XCTAssertTrue(try Self.iOSBranch(after: quarterStart, in: source).contains("guard !isBookPlaying() else { return }"))
        let quarter = try XCTUnwrap(source.components(separatedBy: quarterStart).last?.components(separatedBy: "\n    }\n").first)
        XCTAssertTrue(quarter.contains("Self.announceUnasked("))
        XCTAssertTrue(source.contains("VoiceOverAnnouncer.announceProgress(words, priority: unaskedPriority)"))
        let isAwaited = "let isAwaited = ranLong || state.isCancelling || chapterNaming != nil"
        XCTAssertTrue(try Self.iOSBranch(after: isAwaited, in: source).contains("let saysOneBookAtOnce = true"))
        // The Mac's lines, in their #else branches.
        XCTAssertTrue(source.contains("    #else\n    private static let unaskedPriority = NSAccessibilityPriorityLevel.medium\n    #endif"))
        XCTAssertTrue(source.contains("        #else\n        let saysOneBookAtOnce = isAwaited\n        #endif"))
    }

    /// A failure with no title of its own gets Nothing Imported on the
    /// phone. The Mac keeps the supplied title, which defaults to nil.
    func testAFailedImportsAlertIsTitledOnThePhone() throws {
        let source = try Self.source("ViewModels/LibraryViewModel+Import.swift")
        XCTAssertTrue(source.contains("presentImportFailure(error.localizedDescription, importing: sources)"))
        let branch = try Self.iOSBranch(
            after: "private func presentImportFailure(_ message: String, importing sources: [URL], title: String? = nil) {", in: source
        )
        XCTAssertTrue(branch.contains(
            "presentAlert([message], title: title ?? ImportProgressWording.nothingImportedTitle, keeping: kept)"
        ))
        XCTAssertTrue(source.contains("        #else\n        presentAlert([message], title: title, keeping: kept)\n        #endif"))
    }

    /// When the system's picker itself fails, the phone's sheet closes and the
    /// library's alert says why, as on the Mac; one closed without a choice is
    /// no failure (B85). Read from the source, since no test can make that
    /// picker fail.
    func testAPickerThatFailsIsToldOfOnThePhone() throws {
        let sheet = try Self.source("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        let failure = try XCTUnwrap(sheet.components(separatedBy: "        case .failure(let error):\n").last)
        XCTAssertTrue(failure.hasPrefix(
            "            guard !error.isUserCancellation else { return }\n            dismiss()\n            copier.pickingFailed(error)\n"
        ))
        let copier = try Self.source("Platform/iOS/Services/PhoneImportCopier.swift")
        XCTAssertTrue(copier.contains(
            "library.presentAlert(error.localizedDescription, title: ImportProgressWording.nothingImportedTitle)"
        ))
    }

    /// The shared run tests exercise a stalled download. Check which
    /// alert the iPhone routes it to, including the single-file exception.
    func testAStalledDownloadAmongSeveralFilesIsToldByTheAlertOnThePhone() throws {
        let copier = try Self.source("Platform/iOS/Services/PhoneImportCopier.swift")
        let ending = try XCTUnwrap(copier.components(separatedBy: "        case .copied(let books):\n").dropFirst().first)
        let some = try XCTUnwrap(ending.components(separatedBy: "        case .noRoom:\n").first)
        XCTAssertTrue(some.contains("allCopied: leftOut.isEmpty"), "A missing list can still need a shared Inbox track.")
        XCTAssertTrue(some.contains(#"leftOut.map(\.reason), title: ImportProgressWording.someFilesNotImportedTitle"#), some)
        XCTAssertTrue(some.contains(#"keeping: sentFiles.stillHere(leftOut.map(\.source))"#), some)
        // The no-room branch has the same title. Require the failed
        // branch itself, with every remaining Inbox file for Try Again.
        let none = try XCTUnwrap(ending.components(separatedBy: "        case .stalled, .failed:\n").dropFirst().first)
        XCTAssertTrue(none.contains("reasons, title: ImportProgressWording.nothingImportedTitle, keeping: sentFiles.stillHere(request.urls)"), none)
        XCTAssertTrue(ending.contains(
            "case .stalled(let name) where request.urls.count == 1:\n            library.tellOfImport(PhoneImportWording.downloadFailed(name))"
        ), ending)
    }

    /// What is chosen in Add to Library, a row or files, closes the sheet by the one function that keeps VoiceOver from
    /// going back to the button while the choice opens (FR109). Read from the source, since without VoiceOver a request
    /// made in vain shows nowhere.
    func testAChoiceInAddToLibrarySendsVoiceOverNowhereOnThePhone() throws {
        let sheet = try Self.source("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        for closing in [
            "        default: return\n        }\n        closeForChoice()\n",
            "            closeForChoice()\n            copier.addPicked(urls, for: request)\n",
            "    private func closeForChoice() {\n        copier.choseInAddToLibrary()\n        dismiss()\n",
        ] {
            XCTAssertTrue(sheet.contains(closing), closing)
        }
    }

    // MARK: - Helpers

    /// The app source file at `path`, under the source folder.
    private static func source(_ path: String) throws -> String {
        try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text of the first `#if os(iOS)` branch after `anchor`, up to its
    /// `#else` or `#endif`.
    private static func iOSBranch(after anchor: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: anchor), "\(anchor) moved")
        let branch = try XCTUnwrap(source.range(of: "#if os(iOS)", range: start.upperBound..<source.endIndex), "No iOS branch after \(anchor)")
        let rest = source[branch.upperBound...]
        let end = [rest.range(of: "#else"), rest.range(of: "#endif")].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
        let close = try XCTUnwrap(end, "The iOS branch after \(anchor) never closes")
        return String(source[branch.upperBound..<close.lowerBound])
    }

    /// Whether `range` lies between an `#if os(iOS)` and the next `#else` or
    /// `#endif` after it, with no other `#if` between.
    private static func isInsideIOSBranch(_ range: Range<String.Index>, of source: String) -> Bool {
        guard let opening = source.range(of: "#if os(iOS)", options: .backwards, range: source.startIndex..<range.lowerBound) else {
            return false
        }
        let between = source[opening.upperBound..<range.lowerBound]
        return !between.contains("#else") && !between.contains("#endif") && !between.contains("#if ")
    }
}
