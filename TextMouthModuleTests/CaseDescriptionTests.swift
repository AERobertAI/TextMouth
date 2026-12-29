import XCTest
// The two of SwiftSoup's types a test here names, and no more: the module has names the libraries have too.
import enum SwiftSoup.Exception
import enum SwiftSoup.ExceptionType
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthFeeds
@testable import TextMouthParsers
@testable import TextMouthSearch

// The libraries are built without Swift's reflection metadata (December 6, 2026; project.yml's
// TextMouthModuleLibrary), which the standard library reads to print an enum's case: without it a plain
// case prints as `Plain(rawValue: 1)` and a case with a value as its bare type name. Each library type that
// the debug log or a test prints writes its own text instead (`SelfDescribingCase`, `NamedCase`), exactly the
// text the metadata gave. The expected texts below are what a build that held the metadata printed for the
// same declarations, case by case (a probe of December 6, 2026 that compiled each type's own declaration into
// a module of the same name, and printed it with `print` and `String(reflecting:)`).
//
// A value prints three ways, each checked: `String(describing:)`, which is what `print` and an interpolation
// write; `String(reflecting:)`, which writes the type's qualified name and a dot before it; and as an element of
// an array, which prints each element the second way. A value held as `any Error` or `Any`, as the debug log's
// `"\(error)"` holds it, reads the same text through a dynamic cast.

/// The text of each library case that is printed, by `print`, by `String(reflecting:)`, and in an array.
final class CaseDescriptionTests: XCTestCase {
    /// Every case of `EmailDamage`, which prints its name. A refusal never includes a private message or a memory address.
    func testEmailDamage() {
        assertNames(
            [EmailDamage.malformed, .lineTooLong, .headersTooLong],
            ["malformed", "lineTooLong", "headersTooLong"],
            "TextMouthParsers.EmailDamage"
        )
    }

    /// The libraries have no reflection metadata, which this suite tests with: a struct of a library shows
    /// `Mirror` no fields. If this fails, a library has its metadata again and the descriptions below are no
    /// longer what the shipped app prints.
    func testTheLibrariesHaveNoReflectionMetadata() {
        let skipped = TarSkippedMember(name: "node", kind: .device)
        XCTAssertTrue(Mirror(reflecting: skipped).children.isEmpty)
        XCTAssertEqual(String(reflecting: TarMember.Kind.self), "TextMouthArchives.TarMember.Kind")
    }

    /// Asserts that `value` prints as `printed`, reflects as `qualified` and a dot before `printed`, and is an
    /// array element printed the second way, also when it is held as `Any`.
    private func assertText<Value>(
        _ value: Value, _ printed: String, _ qualified: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(String(describing: value), printed, file: file, line: line)
        XCTAssertEqual(String(reflecting: value), qualified + "." + printed, file: file, line: line)
        XCTAssertEqual(String(describing: [value]), "[" + qualified + "." + printed + "]", file: file, line: line)
        XCTAssertEqual(String(describing: value as Any), printed, file: file, line: line)
    }

    /// Asserts `assertText` for each of `cases`, and that the cases list every case of their type.
    private func assertNames<Case: NamedCase>(
        _ cases: [Case], _ names: [String], _ qualified: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(cases.map { $0.rawValue }, names, "the raw values are the case names", file: file, line: line)
        for (value, name) in zip(cases, names) {
            assertText(value, name, qualified, file: file, line: line)
        }
    }

    /// Every case of `RARError.Damage`, which prints its name.
    func testPlainCasesOfRARErrorDamage() {
        assertNames(
            [RARError.Damage.header, .headerChecksum, .fileHeader, .fileBlocks, .encryptionRecord, .lengthTable, .huffmanCode, .blockHeader, .filter, .compressedData, .memberTooLong, .ppmModel, .vmProgram],
            ["header", "headerChecksum", "fileHeader", "fileBlocks", "encryptionRecord", "lengthTable", "huffmanCode", "blockHeader", "filter", "compressedData", "memberTooLong", "ppmModel", "vmProgram"],
            "TextMouthArchives.RARError.Damage"
        )
    }

    /// Every case of `RARError.Limit`, which prints its name.
    func testPlainCasesOfRARErrorLimit() {
        assertNames(
            [RARError.Limit.header, .dictionary, .member, .filters, .count, .names, .keyDerivations],
            ["header", "dictionary", "member", "filters", "count", "names", "keyDerivations"],
            "TextMouthArchives.RARError.Limit"
        )
    }

    /// Every case of `SevenZipError.Damage`, which prints its name.
    func testPlainCasesOfSevenZipErrorDamage() {
        assertNames(
            [SevenZipError.Damage.signatureHeader, .header, .folder, .coderProperties, .lzma, .lzma2, .ppmd, .deflate, .bzip2, .zstandard],
            ["signatureHeader", "header", "folder", "coderProperties", "lzma", "lzma2", "ppmd", "deflate", "bzip2", "zstandard"],
            "TextMouthArchives.SevenZipError.Damage"
        )
    }

    /// Every case of `SevenZipError.Limit`, which prints its name.
    func testPlainCasesOfSevenZipErrorLimit() {
        assertNames(
            [SevenZipError.Limit.header, .dictionary, .member, .count, .keyDerivations],
            ["header", "dictionary", "member", "count", "keyDerivations"],
            "TextMouthArchives.SevenZipError.Limit"
        )
    }

    /// Every case of `ZstdError.Damage`, which prints its name.
    func testPlainCasesOfZstdErrorDamage() {
        assertNames(
            [ZstdError.Damage.frameHeader, .blockHeader, .literals, .huffmanTable, .huffmanStream, .fseTable, .sequences, .offset, .blockSize, .contentSize, .trailingData],
            ["frameHeader", "blockHeader", "literals", "huffmanTable", "huffmanStream", "fseTable", "sequences", "offset", "blockSize", "contentSize", "trailingData"],
            "TextMouthArchives.ZstdError.Damage"
        )
    }

    /// Every case of `ZstdError.Limit`, which prints its name.
    func testPlainCasesOfZstdErrorLimit() {
        assertNames(
            [ZstdError.Limit.window, .output],
            ["window", "output"],
            "TextMouthArchives.ZstdError.Limit"
        )
    }

    /// Every case of `TarError.Damage`, which prints its name.
    func testPlainCasesOfTarErrorDamage() {
        assertNames(
            [TarError.Damage.header, .extendedHeader, .truncated, .changedMember, .gzip, .bzip2, .xz, .lzma2, .xzCheck, .zstandard, .zstandardChecksum, .truncatedStream],
            ["header", "extendedHeader", "truncated", "changedMember", "gzip", "bzip2", "xz", "lzma2", "xzCheck", "zstandard", "zstandardChecksum", "truncatedStream"],
            "TextMouthArchives.TarError.Damage"
        )
    }

    /// Every case of `TarError.Limit`, which prints its name.
    func testPlainCasesOfTarErrorLimit() {
        assertNames(
            [TarError.Limit.header, .member, .count, .names, .dictionary, .stream],
            ["header", "member", "count", "names", "dictionary", "stream"],
            "TextMouthArchives.TarError.Limit"
        )
    }

    /// Every case of `TarMember.Kind`, which prints its name.
    func testPlainCasesOfTarMemberKind() {
        assertNames(
            [TarMember.Kind.file, .directory, .link],
            ["file", "directory", "link"],
            "TextMouthArchives.TarMember.Kind"
        )
    }

    /// Every case of `TarSkippedMember.Kind`, which prints its name.
    func testPlainCasesOfTarSkippedMemberKind() {
        assertNames(
            [TarSkippedMember.Kind.device, .fifo, .sparse, .other],
            ["device", "fifo", "sparse", "other"],
            "TextMouthArchives.TarSkippedMember.Kind"
        )
    }

    /// Every case of `IWorkKind`, which prints its name.
    func testPlainCasesOfIWorkKind() {
        assertNames(
            [IWorkKind.pages, .keynote, .numbers],
            ["pages", "keynote", "numbers"],
            "TextMouthParsers.IWorkKind"
        )
    }

    /// Every case of `MarkdownNode.Kind`, which prints its name.
    func testPlainCasesOfMarkdownNodeKind() {
        assertNames(
            [MarkdownNode.Kind.document, .blockQuote, .list, .listItem, .codeBlock, .htmlBlock, .paragraph, .heading, .thematicBreak, .table, .tableHeader, .tableRow, .tableCell, .text, .softBreak, .lineBreak, .inlineCode, .inlineHTML, .emphasis, .strong, .strikethrough, .link, .image, .inlineAttributes, .other],
            ["document", "blockQuote", "list", "listItem", "codeBlock", "htmlBlock", "paragraph", "heading", "thematicBreak", "table", "tableHeader", "tableRow", "tableCell", "text", "softBreak", "lineBreak", "inlineCode", "inlineHTML", "emphasis", "strong", "strikethrough", "link", "image", "inlineAttributes", "other"],
            "TextMouthParsers.MarkdownNode.Kind"
        )
    }

    /// Every case of `AudioPlaybackFailure.Reason` the probe printed, with each value as the cases printed it.
    func testCasesOfAudioPlaybackFailureReason() {
        assertText(AudioPlaybackFailure.Reason.fileMissing, "fileMissing", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.fileUnreadable, "fileUnreadable", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.failedDuringPlayback, "failedDuringPlayback", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.stalled, "stalled", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.stoppedResponding, "stoppedResponding", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.memoryRunaway(footprint: 8_589_934_592), "memoryRunaway(footprint: 8589934592)", "TextMouthParsers.AudioPlaybackFailure.Reason")
        assertText(AudioPlaybackFailure.Reason.memoryRunaway(footprint: 0), "memoryRunaway(footprint: 0)", "TextMouthParsers.AudioPlaybackFailure.Reason")
    }

    /// Every case of `StopReason` a probe printed on December 21, 2026, which each failure that holds one prints too: without
    /// this text every kill printed the same reason, its type's name.
    func testCasesOfStopReason() {
        assertText(StopReason.tookTooLong(seconds: 61.2), "tookTooLong(seconds: 61.2)", "TextMouthBase.StopReason")
        assertText(StopReason.usedTooMuchMemory(bytes: 1_073_741_824), "usedTooMuchMemory(bytes: 1073741824)", "TextMouthBase.StopReason")
        assertText(StopReason.madeNoProgress(seconds: 20), "madeNoProgress(seconds: 20.0)", "TextMouthBase.StopReason")
        assertText(StopReason.usedTooMuchProcessorTime(seconds: 240), "usedTooMuchProcessorTime(seconds: 240.0)", "TextMouthBase.StopReason")
        assertText(StopReason.wroteTooMuch(bytes: 64), "wroteTooMuch(bytes: 64)", "TextMouthBase.StopReason")
        assertText(StopReason.neededTooMuchMemory, "neededTooMuchMemory", "TextMouthBase.StopReason")
        assertText(StopReason.memoryGrew(bytes: 0), "memoryGrew(bytes: 0)", "TextMouthBase.StopReason")
        assertText(StopReason.beganShortOfMemory(freeBytes: 419_430_400), "beganShortOfMemory(freeBytes: 419430400)", "TextMouthBase.StopReason")
    }

    /// Every case of `RARError.Unsupported` the probe printed, with each value as the cases printed it.
    func testCasesOfRARErrorUnsupported() {
        assertText(RARError.Unsupported.oldFormat, "oldFormat", "TextMouthArchives.RARError.Unsupported")
        assertText(RARError.Unsupported.compression(version: 15), "compression(version: 15)", "TextMouthArchives.RARError.Unsupported")
        assertText(RARError.Unsupported.filter, "filter", "TextMouthArchives.RARError.Unsupported")
        assertText(RARError.Unsupported.encryption, "encryption", "TextMouthArchives.RARError.Unsupported")
        assertText(RARError.Unsupported.mixedDecoders, "mixedDecoders", "TextMouthArchives.RARError.Unsupported")
    }

    /// Every case of `SevenZipError.Unsupported` the probe printed, with each value as the cases printed it.
    func testCasesOfSevenZipErrorUnsupported() {
        assertText(SevenZipError.Unsupported.method("Deflate64"), "method(\"Deflate64\")", "TextMouthArchives.SevenZipError.Unsupported")
        assertText(SevenZipError.Unsupported.method("a \"quoted\" name"), "method(\"a \\\"quoted\\\" name\")", "TextMouthArchives.SevenZipError.Unsupported")
        assertText(SevenZipError.Unsupported.coderLayout, "coderLayout", "TextMouthArchives.SevenZipError.Unsupported")
        assertText(SevenZipError.Unsupported.formatVersion, "formatVersion", "TextMouthArchives.SevenZipError.Unsupported")
        assertText(SevenZipError.Unsupported.zstandard(.needsDictionary), "zstandard(TextMouthArchives.ZstdError.needsDictionary)", "TextMouthArchives.SevenZipError.Unsupported")
        assertText(SevenZipError.Unsupported.zstandard(.damaged(.offset)), "zstandard(TextMouthArchives.ZstdError.damaged(TextMouthArchives.ZstdError.Damage.offset))", "TextMouthArchives.SevenZipError.Unsupported")
    }

    /// Every case of `TarError.Unsupported` the probe printed, with each value as the cases printed it.
    func testCasesOfTarErrorUnsupported() {
        assertText(TarError.Unsupported.method("SPARC"), "method(\"SPARC\")", "TextMouthArchives.TarError.Unsupported")
        assertText(TarError.Unsupported.zstandard(.oldFormat), "zstandard(TextMouthArchives.ZstdError.oldFormat)", "TextMouthArchives.TarError.Unsupported")
        assertText(TarError.Unsupported.zstandard(.tooLarge(.window)), "zstandard(TextMouthArchives.ZstdError.tooLarge(TextMouthArchives.ZstdError.Limit.window))", "TextMouthArchives.TarError.Unsupported")
    }

    /// Every case of `AudioMarkerList.WriteError` the probe printed, with each value as the cases printed it.
    func testCasesOfAudioMarkerListWriteError() {
        assertText(AudioMarkerList.WriteError.notMarkable, "notMarkable", "TextMouthParsers.AudioMarkerList.WriteError")
        assertText(AudioMarkerList.WriteError.refused(-50), "refused(-50)", "TextMouthParsers.AudioMarkerList.WriteError")
        assertText(AudioMarkerList.WriteError.refused(0), "refused(0)", "TextMouthParsers.AudioMarkerList.WriteError")
    }

    /// Every case of `RARError` the probe printed, with each value as the cases printed it.
    func testCasesOfRARError() {
        assertText(RARError.notRAR, "notRAR", "TextMouthArchives.RARError")
        assertText(RARError.truncated, "truncated", "TextMouthArchives.RARError")
        assertText(RARError.checksumMismatch, "checksumMismatch", "TextMouthArchives.RARError")
        assertText(RARError.passwordRequired, "passwordRequired", "TextMouthArchives.RARError")
        assertText(RARError.wrongPassword, "wrongPassword", "TextMouthArchives.RARError")
        assertText(RARError.wrongPasswordOrDamaged, "wrongPasswordOrDamaged", "TextMouthArchives.RARError")
        assertText(RARError.missingVolume, "missingVolume", "TextMouthArchives.RARError")
        assertText(RARError.unusableName, "unusableName", "TextMouthArchives.RARError")
        assertText(RARError.endOfInput, "endOfInput", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.header), "damaged(TextMouthArchives.RARError.Damage.header)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.headerChecksum), "damaged(TextMouthArchives.RARError.Damage.headerChecksum)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.fileHeader), "damaged(TextMouthArchives.RARError.Damage.fileHeader)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.fileBlocks), "damaged(TextMouthArchives.RARError.Damage.fileBlocks)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.encryptionRecord), "damaged(TextMouthArchives.RARError.Damage.encryptionRecord)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.lengthTable), "damaged(TextMouthArchives.RARError.Damage.lengthTable)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.huffmanCode), "damaged(TextMouthArchives.RARError.Damage.huffmanCode)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.blockHeader), "damaged(TextMouthArchives.RARError.Damage.blockHeader)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.filter), "damaged(TextMouthArchives.RARError.Damage.filter)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.compressedData), "damaged(TextMouthArchives.RARError.Damage.compressedData)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.memberTooLong), "damaged(TextMouthArchives.RARError.Damage.memberTooLong)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.ppmModel), "damaged(TextMouthArchives.RARError.Damage.ppmModel)", "TextMouthArchives.RARError")
        assertText(RARError.damaged(.vmProgram), "damaged(TextMouthArchives.RARError.Damage.vmProgram)", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.oldFormat), "unsupported(TextMouthArchives.RARError.Unsupported.oldFormat)", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.compression(version: 15)), "unsupported(TextMouthArchives.RARError.Unsupported.compression(version: 15))", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.compression(version: 29)), "unsupported(TextMouthArchives.RARError.Unsupported.compression(version: 29))", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.filter), "unsupported(TextMouthArchives.RARError.Unsupported.filter)", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.encryption), "unsupported(TextMouthArchives.RARError.Unsupported.encryption)", "TextMouthArchives.RARError")
        assertText(RARError.unsupported(.mixedDecoders), "unsupported(TextMouthArchives.RARError.Unsupported.mixedDecoders)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.header), "tooLarge(TextMouthArchives.RARError.Limit.header)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.dictionary), "tooLarge(TextMouthArchives.RARError.Limit.dictionary)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.member), "tooLarge(TextMouthArchives.RARError.Limit.member)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.filters), "tooLarge(TextMouthArchives.RARError.Limit.filters)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.count), "tooLarge(TextMouthArchives.RARError.Limit.count)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.names), "tooLarge(TextMouthArchives.RARError.Limit.names)", "TextMouthArchives.RARError")
        assertText(RARError.tooLarge(.keyDerivations), "tooLarge(TextMouthArchives.RARError.Limit.keyDerivations)", "TextMouthArchives.RARError")
    }

    /// Every case of `SevenZipError` the probe printed, with each value as the cases printed it.
    func testCasesOfSevenZipError() {
        assertText(SevenZipError.notSevenZip, "notSevenZip", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.truncated, "truncated", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.checksumMismatch, "checksumMismatch", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.passwordRequired, "passwordRequired", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.wrongPasswordOrDamaged, "wrongPasswordOrDamaged", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.signatureHeader), "damaged(TextMouthArchives.SevenZipError.Damage.signatureHeader)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.header), "damaged(TextMouthArchives.SevenZipError.Damage.header)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.folder), "damaged(TextMouthArchives.SevenZipError.Damage.folder)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.coderProperties), "damaged(TextMouthArchives.SevenZipError.Damage.coderProperties)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.lzma), "damaged(TextMouthArchives.SevenZipError.Damage.lzma)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.lzma2), "damaged(TextMouthArchives.SevenZipError.Damage.lzma2)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.ppmd), "damaged(TextMouthArchives.SevenZipError.Damage.ppmd)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.deflate), "damaged(TextMouthArchives.SevenZipError.Damage.deflate)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.bzip2), "damaged(TextMouthArchives.SevenZipError.Damage.bzip2)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.damaged(.zstandard), "damaged(TextMouthArchives.SevenZipError.Damage.zstandard)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unsupported(.method("Deflate64")), "unsupported(TextMouthArchives.SevenZipError.Unsupported.method(\"Deflate64\"))", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unsupported(.coderLayout), "unsupported(TextMouthArchives.SevenZipError.Unsupported.coderLayout)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unsupported(.formatVersion), "unsupported(TextMouthArchives.SevenZipError.Unsupported.formatVersion)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unsupported(.zstandard(TextMouthArchives.ZstdError.needsDictionary)), "unsupported(TextMouthArchives.SevenZipError.Unsupported.zstandard(TextMouthArchives.ZstdError.needsDictionary))", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unsupported(.zstandard(TextMouthArchives.ZstdError.oldFormat)), "unsupported(TextMouthArchives.SevenZipError.Unsupported.zstandard(TextMouthArchives.ZstdError.oldFormat))", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.tooLarge(.header), "tooLarge(TextMouthArchives.SevenZipError.Limit.header)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.unusableName, "unusableName", "TextMouthArchives.SevenZipError")
        let failed = NSError(domain: "Test", code: 3, userInfo: [NSFilePathErrorKey: "secret.7z"])
        assertText(SevenZipError.readFailed(failed), "readFailed(Test 3)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.tooLarge(.dictionary), "tooLarge(TextMouthArchives.SevenZipError.Limit.dictionary)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.tooLarge(.member), "tooLarge(TextMouthArchives.SevenZipError.Limit.member)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.tooLarge(.count), "tooLarge(TextMouthArchives.SevenZipError.Limit.count)", "TextMouthArchives.SevenZipError")
        assertText(SevenZipError.tooLarge(.keyDerivations), "tooLarge(TextMouthArchives.SevenZipError.Limit.keyDerivations)", "TextMouthArchives.SevenZipError")
    }

    /// Every case of `ZstdError` the probe printed, with each value as the cases printed it.
    func testCasesOfZstdError() {
        assertText(ZstdError.notZstandard, "notZstandard", "TextMouthArchives.ZstdError")
        assertText(ZstdError.truncated, "truncated", "TextMouthArchives.ZstdError")
        assertText(ZstdError.checksumMismatch, "checksumMismatch", "TextMouthArchives.ZstdError")
        assertText(ZstdError.needsDictionary, "needsDictionary", "TextMouthArchives.ZstdError")
        assertText(ZstdError.oldFormat, "oldFormat", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.frameHeader), "damaged(TextMouthArchives.ZstdError.Damage.frameHeader)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.blockHeader), "damaged(TextMouthArchives.ZstdError.Damage.blockHeader)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.literals), "damaged(TextMouthArchives.ZstdError.Damage.literals)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.huffmanTable), "damaged(TextMouthArchives.ZstdError.Damage.huffmanTable)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.huffmanStream), "damaged(TextMouthArchives.ZstdError.Damage.huffmanStream)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.fseTable), "damaged(TextMouthArchives.ZstdError.Damage.fseTable)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.sequences), "damaged(TextMouthArchives.ZstdError.Damage.sequences)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.offset), "damaged(TextMouthArchives.ZstdError.Damage.offset)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.blockSize), "damaged(TextMouthArchives.ZstdError.Damage.blockSize)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.contentSize), "damaged(TextMouthArchives.ZstdError.Damage.contentSize)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.damaged(.trailingData), "damaged(TextMouthArchives.ZstdError.Damage.trailingData)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.tooLarge(.window), "tooLarge(TextMouthArchives.ZstdError.Limit.window)", "TextMouthArchives.ZstdError")
        assertText(ZstdError.tooLarge(.output), "tooLarge(TextMouthArchives.ZstdError.Limit.output)", "TextMouthArchives.ZstdError")
    }

    /// Every case of `TarError` the probe printed, with each value as the cases printed it.
    func testCasesOfTarError() {
        assertText(TarError.damaged(.header), "damaged(TextMouthArchives.TarError.Damage.header)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.extendedHeader), "damaged(TextMouthArchives.TarError.Damage.extendedHeader)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.truncated), "damaged(TextMouthArchives.TarError.Damage.truncated)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.changedMember), "damaged(TextMouthArchives.TarError.Damage.changedMember)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.gzip), "damaged(TextMouthArchives.TarError.Damage.gzip)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.bzip2), "damaged(TextMouthArchives.TarError.Damage.bzip2)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.xz), "damaged(TextMouthArchives.TarError.Damage.xz)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.lzma2), "damaged(TextMouthArchives.TarError.Damage.lzma2)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.xzCheck), "damaged(TextMouthArchives.TarError.Damage.xzCheck)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.zstandard), "damaged(TextMouthArchives.TarError.Damage.zstandard)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.zstandardChecksum), "damaged(TextMouthArchives.TarError.Damage.zstandardChecksum)", "TextMouthArchives.TarError")
        assertText(TarError.damaged(.truncatedStream), "damaged(TextMouthArchives.TarError.Damage.truncatedStream)", "TextMouthArchives.TarError")
        assertText(TarError.unsupported(.method("SPARC")), "unsupported(TextMouthArchives.TarError.Unsupported.method(\"SPARC\"))", "TextMouthArchives.TarError")
        assertText(TarError.unsupported(.zstandard(TextMouthArchives.ZstdError.oldFormat)), "unsupported(TextMouthArchives.TarError.Unsupported.zstandard(TextMouthArchives.ZstdError.oldFormat))", "TextMouthArchives.TarError")
        assertText(TarError.unsupported(.zstandard(TextMouthArchives.ZstdError.damaged(TextMouthArchives.ZstdError.Damage.literals))), "unsupported(TextMouthArchives.TarError.Unsupported.zstandard(TextMouthArchives.ZstdError.damaged(TextMouthArchives.ZstdError.Damage.literals)))", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.header), "tooLarge(TextMouthArchives.TarError.Limit.header)", "TextMouthArchives.TarError")
        assertText(TarError.unusableName, "unusableName", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.member), "tooLarge(TextMouthArchives.TarError.Limit.member)", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.count), "tooLarge(TextMouthArchives.TarError.Limit.count)", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.names), "tooLarge(TextMouthArchives.TarError.Limit.names)", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.dictionary), "tooLarge(TextMouthArchives.TarError.Limit.dictionary)", "TextMouthArchives.TarError")
        assertText(TarError.tooLarge(.stream), "tooLarge(TextMouthArchives.TarError.Limit.stream)", "TextMouthArchives.TarError")
    }

    /// Every case of `MarkupRefusal` the probe printed, with each value as the cases printed it.
    func testCasesOfMarkupRefusal() {
        assertText(MarkupRefusal.nestedTooDeeply(limit: 128), "nestedTooDeeply(limit: 128)", "TextMouthParsers.MarkupRefusal")
        assertText(MarkupRefusal.tooMuchMarkup, "tooMuchMarkup", "TextMouthParsers.MarkupRefusal")
        assertText(MarkupRefusal.tooManyAttributes(limit: 500), "tooManyAttributes(limit: 500)", "TextMouthParsers.MarkupRefusal")
        assertText(MarkupRefusal.tooMuchWork, "tooMuchWork", "TextMouthParsers.MarkupRefusal")
    }

    /// Every case of `ExportWalkError` the probe printed, with each value as the cases printed it.
    func testCasesOfExportWalkError() {
        assertText(ExportWalkError.nestedTooDeeply(chapter: nil, limit: 128), "nestedTooDeeply(chapter: nil, limit: 128)", "TextMouthExport.ExportWalkError")
        assertText(ExportWalkError.nestedTooDeeply(chapter: 3, limit: 128), "nestedTooDeeply(chapter: Optional(3), limit: 128)", "TextMouthExport.ExportWalkError")
    }

    // MARK: - Errors a Test May Throw (Q63)

    // XCTest prints an error a test throws with `String(describing:)` on `any Error`, outside every library, where
    // the libraries' own guard (ReflectionPrintGuard.swift) sees nothing: an error enum with no text of its own
    // printed as `TypeName(rawValue: <an address>)`, and the failure's reason was lost (Q63, December 13, 2026).
    // The expected texts are what a build with the metadata prints for the same declarations (a stand-alone
    // sample of December 13, 2026, compiled with and without `-disable-reflection-metadata`).

    /// Every case of `ZipDecryptor.Failure`, which prints its name.
    func testCasesOfZipDecryptorFailure() {
        assertText(ZipDecryptor.Failure.wrongPassword, "wrongPassword", "TextMouthArchives.ZipDecryptor.Failure")
        assertText(ZipDecryptor.Failure.unsupported, "unsupported", "TextMouthArchives.ZipDecryptor.Failure")
        assertText(ZipDecryptor.Failure.damaged, "damaged", "TextMouthArchives.ZipDecryptor.Failure")
    }

    /// Every case of `OfficeCryptoDecryptor.Failure`, which prints its name.
    func testCasesOfOfficeCryptoDecryptorFailure() {
        let qualified = "TextMouthParsers.OfficeCryptoDecryptor.Failure"
        assertText(OfficeCryptoDecryptor.Failure.wrongPassword, "wrongPassword", qualified)
        assertText(OfficeCryptoDecryptor.Failure.unsupported, "unsupported", qualified)
        assertText(OfficeCryptoDecryptor.Failure.damaged, "damaged", qualified)
    }

    /// Every case of `LegacyWordEncryption.Failure`, which prints its name.
    func testCasesOfLegacyWordEncryptionFailure() {
        let qualified = "TextMouthParsers.LegacyWordEncryption.Failure"
        assertText(LegacyWordEncryption.Failure.wrongPassword, "wrongPassword", qualified)
        assertText(LegacyWordEncryption.Failure.unsupported, "unsupported", qualified)
        assertText(LegacyWordEncryption.Failure.damaged, "damaged", qualified)
    }

    /// Every case of `OpenDocumentDecryptor.Failure`, which prints its name.
    func testCasesOfOpenDocumentDecryptorFailure() {
        let qualified = "TextMouthParsers.OpenDocumentDecryptor.Failure"
        assertText(OpenDocumentDecryptor.Failure.wrongPassword, "wrongPassword", qualified)
        assertText(OpenDocumentDecryptor.Failure.unsupported, "unsupported", qualified)
        assertText(OpenDocumentDecryptor.Failure.damaged, "damaged", qualified)
    }

    /// Every case of `BrailleTableUnpacker.Failure`, with its file name or its sentence quoted.
    func testCasesOfBrailleTableUnpackerFailure() {
        let qualified = "TextMouthParsers.BrailleTableUnpacker.Failure"
        assertText(BrailleTableUnpacker.Failure.unknownFile("en-ueb-g2.ctb"), "unknownFile(\"en-ueb-g2.ctb\")", qualified)
        assertText(
            BrailleTableUnpacker.Failure.unavailable("the pack is damaged"), "unavailable(\"the pack is damaged\")", qualified
        )
    }

    /// Every case of `UnlockFailure`, which prints its name.
    func testCasesOfUnlockFailure() {
        assertText(UnlockFailure.wrongPassword, "wrongPassword", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.unsupported, "unsupported", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.tooLarge, "tooLarge", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.missingVolume, "missingVolume", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.unusableName, "unusableName", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.readFailed, "readFailed", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.damaged, "damaged", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.notProtected, "notProtected", "TextMouthParsers.UnlockFailure")
        assertText(UnlockFailure.wrongPasswordOrDamaged, "wrongPasswordOrDamaged", "TextMouthParsers.UnlockFailure")
    }

    /// The one case of `EPUBNarrationError`, with its two values.
    func testCasesOfEPUBNarrationError() {
        assertText(
            EPUBNarrationError.referenceOutsideBook(reference: "../../a.mp3", file: "OEBPS/one.smil"),
            "referenceOutsideBook(reference: \"../../a.mp3\", file: \"OEBPS/one.smil\")", "TextMouthParsers.EPUBNarrationError"
        )
    }

    /// The one case of `FictionBookError`, with its value.
    func testCasesOfFictionBookError() {
        assertText(FictionBookError.damaged(reason: "line 7"), "damaged(reason: \"line 7\")", "TextMouthParsers.FictionBookError")
    }

    /// Every case of `PronunciationLexicon.ReadError`, which prints its name.
    func testCasesOfPronunciationLexiconReadError() {
        let qualified = "TextMouthParsers.PronunciationLexicon.ReadError"
        assertText(PronunciationLexicon.ReadError.notXML, "notXML", qualified)
        assertText(PronunciationLexicon.ReadError.notALexicon, "notALexicon", qualified)
        assertText(PronunciationLexicon.ReadError.tooLarge, "tooLarge", qualified)
        assertText(PronunciationLexicon.ReadError.declaresEntities, "declaresEntities", qualified)
    }

    /// Every case of `AudioMediaProblem`; a sample form prints as the struct it is, with its qualified name.
    func testCasesOfAudioMediaProblem() {
        assertText(AudioMediaProblem.cannotOpen, "cannotOpen", "TextMouthParsers.AudioMediaProblem")
        assertText(AudioMediaProblem.noAudio, "noAudio", "TextMouthParsers.AudioMediaProblem")
        assertText(AudioMediaProblem.cannotDecode, "cannotDecode", "TextMouthParsers.AudioMediaProblem")
        assertText(AudioMediaProblem.endsEarly, "endsEarly", "TextMouthParsers.AudioMediaProblem")
        assertText(
            AudioMediaProblem.unsupportedSamples(AudioSampleForm(bits: 64, isFloat: false)),
            "unsupportedSamples(TextMouthParsers.AudioSampleForm(bits: 64, isFloat: false))",
            "TextMouthParsers.AudioMediaProblem"
        )
        assertText(
            AudioMediaProblem.unsupportedSamples(AudioSampleForm(bits: 16, isFloat: true)),
            "unsupportedSamples(TextMouthParsers.AudioSampleForm(bits: 16, isFloat: true))",
            "TextMouthParsers.AudioMediaProblem"
        )
    }

    /// Every case of `AudioParseError`, by which TextMouth tells one refusal of an audiobook from another (B105); a
    /// section prints as the struct it is.
    func testCasesOfAudioParseError() {
        let qualified = "TextMouthParsers.AudioParseError"
        let (first, second) = (AudioSectionName(title: "Tide Tables", number: 1), AudioSectionName(title: "", number: 2))
        let firstText = "TextMouthParsers.AudioSectionName(title: \"Tide Tables\", number: 1)"
        let secondText = "TextMouthParsers.AudioSectionName(title: \"\", number: 2)"
        assertText(AudioParseError.invalidDuration, "invalidDuration", qualified)
        assertText(AudioParseError.noAudioFiles, "noAudioFiles", qualified)
        assertText(AudioParseError.unsupportedFormat, "unsupportedFormat", qualified)
        assertText(AudioParseError.invalidSegment, "invalidSegment", qualified)
        assertText(
            AudioParseError.unplayableFile(file: "Disc 2/03.mp3", problem: .cannotOpen),
            "unplayableFile(file: \"Disc 2/03.mp3\", problem: TextMouthParsers.AudioMediaProblem.cannotOpen)", qualified
        )
        assertText(
            AudioParseError.sectionStartsPastEnd(section: first, file: "a.mp3", start: 90, fileDuration: 60),
            "sectionStartsPastEnd(section: \(firstText), file: \"a.mp3\", start: 90.0, fileDuration: 60.0)", qualified
        )
        assertText(
            AudioParseError.sectionEndsPastEnd(section: second, file: "a.mp3", end: 90.5, fileDuration: 60),
            "sectionEndsPastEnd(section: \(secondText), file: \"a.mp3\", end: 90.5, fileDuration: 60.0)", qualified
        )
        assertText(
            AudioParseError.sectionStartsBeforeEarlierSection(
                section: second, file: "a.mp3", start: 5, earlierSection: first, earlierStart: 30
            ),
            "sectionStartsBeforeEarlierSection(section: \(secondText), file: \"a.mp3\", start: 5.0, "
                + "earlierSection: \(firstText), earlierStart: 30.0)", qualified
        )
    }

    /// Every case of `OwnAudioError`, with a refusal's reason labelled and quoted.
    func testCasesOfOwnAudioError() {
        assertText(OwnAudioError.notThisFormat, "notThisFormat", "TextMouthParsers.OwnAudioError")
        assertText(
            OwnAudioError.unsupported(reason: "it is locked with a password"),
            "unsupported(reason: \"it is locked with a password\")", "TextMouthParsers.OwnAudioError"
        )
        assertText(OwnAudioError.truncated, "truncated", "TextMouthParsers.OwnAudioError")
        assertText(OwnAudioError.damaged, "damaged", "TextMouthParsers.OwnAudioError")
        assertText(OwnAudioError.companionDamaged, "companionDamaged", "TextMouthParsers.OwnAudioError")
    }

    /// Every case of `IWorkDamage`, which prints its name.
    func testCasesOfIWorkDamage() {
        assertText(IWorkDamage.malformed, "malformed", "TextMouthParsers.IWorkDamage")
        assertText(IWorkDamage.tooLarge, "tooLarge", "TextMouthParsers.IWorkDamage")
    }

    /// Every case of `OPMLReadError`, with a damaged file's fault and line labelled.
    func testCasesOfOPMLReadError() {
        assertText(OPMLReadError.empty, "empty", "TextMouthFeeds.OPMLReadError")
        assertText(OPMLReadError.notOPML, "notOPML", "TextMouthFeeds.OPMLReadError")
        assertText(
            OPMLReadError.damaged(problem: "an unclosed \"outline\"", line: 12),
            "damaged(problem: \"an unclosed \\\"outline\\\"\", line: 12)", "TextMouthFeeds.OPMLReadError"
        )
        assertText(OPMLReadError.noFeeds, "noFeeds", "TextMouthFeeds.OPMLReadError")
    }

    /// Every case of `FeedParseError`, with a damaged feed's fault, line, and column labelled.
    func testCasesOfFeedParseError() {
        assertText(FeedParseError.empty, "empty", "TextMouthFeeds.FeedParseError")
        assertText(FeedParseError.tooLarge, "tooLarge", "TextMouthFeeds.FeedParseError")
        assertText(FeedParseError.notAFeed, "notAFeed", "TextMouthFeeds.FeedParseError")
        assertText(
            FeedParseError.damaged(problem: "mismatched tag", line: 3, column: 40),
            "damaged(problem: \"mismatched tag\", line: 3, column: 40)", "TextMouthFeeds.FeedParseError"
        )
    }

    /// Every case of `FeedFetchError`, each value labelled, a host quoted, and the time to ask again as an optional
    /// date prints (`nil`, or `Optional(…)` around the date in UTC).
    func testCasesOfFeedFetchError() {
        let qualified = "TextMouthFeeds.FeedFetchError"
        let host = "feeds.example"
        assertText(FeedFetchError.offline, "offline", qualified)
        assertText(FeedFetchError.hostNotFound(host: host), "hostNotFound(host: \"feeds.example\")", qualified)
        assertText(FeedFetchError.timedOut(host: host), "timedOut(host: \"feeds.example\")", qualified)
        assertText(FeedFetchError.notFound, "notFound", qualified)
        assertText(FeedFetchError.needsPassword, "needsPassword", qualified)
        assertText(FeedFetchError.forbidden(host: host), "forbidden(host: \"feeds.example\")", qualified)
        assertText(
            FeedFetchError.tooManyRequests(host: host, retryAfter: nil),
            "tooManyRequests(host: \"feeds.example\", retryAfter: nil)", qualified
        )
        assertText(
            FeedFetchError.tooManyRequests(host: host, retryAfter: Date(timeIntervalSince1970: 0)),
            "tooManyRequests(host: \"feeds.example\", retryAfter: Optional(1970-01-01 00:00:00 +0000))", qualified
        )
        assertText(FeedFetchError.gone, "gone", qualified)
        assertText(
            FeedFetchError.serverError(status: 503, host: host), "serverError(status: 503, host: \"feeds.example\")",
            qualified
        )
        assertText(FeedFetchError.tooLarge(host: host), "tooLarge(host: \"feeds.example\")", qualified)
        assertText(
            FeedFetchError.connectionFailed(host: host, reason: "The connection was lost."),
            "connectionFailed(host: \"feeds.example\", reason: \"The connection was lost.\")", qualified
        )
        assertText(FeedFetchError.notAWebAddress, "notAWebAddress", qualified)
        assertText(FeedFetchError.constrainedNetwork, "constrainedNetwork", qualified)
        assertText(FeedFetchError.cancelled, "cancelled", qualified)
    }

    /// The one case of `LibrarySearchTextStore.StoreError`, with the bytes it needed labelled.
    func testCasesOfLibrarySearchTextStoreStoreError() {
        assertText(
            LibrarySearchTextStore.StoreError.notEnoughSpace(needed: 4_096), "notEnoughSpace(needed: 4096)",
            "TextMouthSearch.LibrarySearchTextStore.StoreError"
        )
    }

    /// Every case of `JSONLines.Mistake`, with the byte a hand-written file goes wrong at.
    func testCasesOfJSONLinesMistake() {
        let qualified = "TextMouthBase.JSONLines.Mistake"
        assertText(JSONLines.Mistake.at(12), "at(12)", qualified)
        assertText(JSONLines.Mistake.nestedTooDeep, "nestedTooDeep", qualified)
    }

    /// An error held as `any Error`, as XCTest holds the one a test throws, prints its own text: the failure Q63
    /// reported, for an enum with a value and for one of plain cases.
    func testAnErrorATestThrowsPrintsItsCase() {
        let withValue: any Error = OwnAudioError.unsupported(reason: "it is locked with a password")
        let plain: any Error = IWorkDamage.malformed
        XCTAssertEqual(String(describing: withValue), "unsupported(reason: \"it is locked with a password\")")
        XCTAssertEqual(String(describing: plain), "malformed")
        XCTAssertEqual(String(reflecting: plain), "TextMouthParsers.IWorkDamage.malformed")
    }

    /// SwiftSoup's error, whose module has no reflection metadata either, prints its case and both its values as the
    /// metadata printed them, held as `any Error` too, and `Mirror` finds nothing in it.
    func testSwiftSoupsErrorPrintsItsKindAndMessage() {
        let kinds: [(ExceptionType, String)] = [
            (.IllegalArgumentException, "IllegalArgumentException"), (.IOException, "IOException"),
            (.XmlDeclaration, "XmlDeclaration"), (.MalformedURLException, "MalformedURLException"),
            (.CloneNotSupportedException, "CloneNotSupportedException"), (.SelectorParseException, "SelectorParseException")
        ]
        for (kind, name) in kinds {
            let thrown: any Error = Exception.Error(type: kind, Message: "Could not parse \"p[\"")
            XCTAssertEqual(
                String(describing: thrown), "Error(type: SwiftSoup.ExceptionType.\(name), Message: \"Could not parse \\\"p[\\\"\")"
            )
            XCTAssertTrue(Mirror(reflecting: thrown).children.isEmpty, "the module has its reflection metadata again")
        }
    }

    /// A reading that recognition stopped (B252) prints what the log says.
    func testAStoppedRecognitionPrintsItsReason() {
        let stopped: any Error = TextRecognitionStopped(TextRecognitionStop(freeBytes: nil))
        XCTAssertEqual(String(describing: stopped), "text recognition stopped")
    }

    /// The one case of `TableCellMap.Refusal`, which prints its name.
    func testCasesOfTableCellMapRefusal() {
        assertText(TableCellMap.Refusal.rowMissing, "rowMissing", "TextMouthParsers.TableCellMap.Refusal")
    }

}
