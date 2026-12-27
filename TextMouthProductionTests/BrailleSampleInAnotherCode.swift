import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

// MARK: - A Braille Sample in Another Code

/// Writes the cells of a North American Braille ASCII file in another braille
/// file code, for the braille tests that need a book in a code the format
/// samples are not written in. One place, shared with the iPhone's unit
/// bundle, so a sample is written in a code in one way only on both
/// platforms.
enum BrailleSampleBytes {
    /// The bytes of a file that holds, in `code`, the cells the North
    /// American Braille ASCII `bytes` hold: each byte that is a cell becomes
    /// the byte `code` writes for the same dots or, in Unicode braille
    /// patterns, the pattern's UTF-8; every other byte (a line end, a form
    /// feed, a tab) is kept as it is.
    static func bytes(_ bytes: [UInt8], writtenIn code: BrailleFileCode) -> [UInt8] {
        var written: [UInt8] = []
        // A pattern takes three bytes, the most a cell can take.
        written.reserveCapacity(bytes.count * 3)
        for byte in bytes {
            guard let dots = SevenBitBrailleTable.northAmerican.dots(forByte: byte) else {
                written.append(byte)
                continue
            }
            switch code.kind {
            case .sevenBit(let table):
                written.append(table.byte(forDots: dots))
            case .unicodePatterns:
                // U+2800 plus the dots, in UTF-8 as Swift itself writes it.
                let pattern = Unicode.Scalar(0x2800 + UInt32(dots)).map { String(Character($0)) } ?? ""
                written += Array(pattern.utf8)
            }
        }
        return written
    }
}

extension XCTestCase {
    /// A copy of the BRF or BRL sample at `relativePath` inside
    /// `TestData/format-samples`, a North American Braille ASCII file, with
    /// its cells written in `code` instead (`BrailleSampleBytes
    /// .bytes(_:writtenIn:)`), named as the sample is, in a new folder of
    /// this test's own. No sample was written in another code by the
    /// software of a country that uses it, so a book of such a copy proves
    /// round trips, not real use. Shared by the tests of the import and of
    /// the re-read in other braille file characters.
    func copyOfBrailleSample(_ relativePath: String, writtenIn code: BrailleFileCode) throws -> URL {
        let copy = try copyOfFormatSample(relativePath)
        let bytes = try [UInt8](Data(contentsOf: copy))
        // Written atomically, in place of the copy, whatever the copy's
        // permissions: the samples' folder itself is never written.
        try Data(BrailleSampleBytes.bytes(bytes, writtenIn: code)).write(to: copy, options: .atomic)
        return copy
    }
}

// MARK: - Samples without emphasis

extension BrailleExportBlocks {
    /// Compare the document's structure independently of emphasis.
    static func blocks(of document: ExportDocument) -> [BrailleBlock] {
        printBlocks(of: document).map(\.block)
    }
}

extension BrailleDocumentWriter {
    /// Lay out a sample with plain print in every block.
    static func pages(of blocks: [BrailleBlock], options: BrailleExportOptions, workingIn folder: URL) throws -> [[String]] {
        try pages(of: blocks.map(BraillePrintBlock.init), options: options, workingIn: folder)
    }

    /// Write a plain sample as BRF.
    static func brf(of blocks: [BrailleBlock], options: BrailleExportOptions, workingIn folder: URL) throws -> Data {
        try brf(of: blocks.map(BraillePrintBlock.init), options: options, workingIn: folder)
    }

    /// Write a plain sample as PEF.
    static func pef(
        of blocks: [BrailleBlock], metadata: PEFMetadata, options: BrailleExportOptions, workingIn folder: URL
    ) throws -> Data {
        try pef(of: blocks.map(BraillePrintBlock.init), metadata: metadata, options: options, workingIn: folder)
    }
}
