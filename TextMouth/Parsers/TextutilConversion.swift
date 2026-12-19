import Foundation
import os
import TextMouthBase

/// The textutil conversions the document reader asks for (FMT13, PG11): a
/// document's HTML, or its plain text with its page breaks, written by
/// Apple's `/usr/bin/textutil` in a child process under the app's watchdog,
/// which only the app can start (`TextutilConverter.html(of:as:workingIn:using:)`).
/// The document reader names this seam alone (FR76): the app's converter
/// conforms to `TextutilConverting`, and `LaunchSeams.install()` installs it
/// first thing at launch (`install(_:)`). Until then every conversion fails
/// as textutil does on a file it cannot read
/// (`TextutilConverter.Failure.unreadable`), after a
/// `TEXTUTIL_CONVERTER_MISSING` line in the debug log, so a document read
/// without the app, in a test or a tool, is refused with the import's own
/// sentence, and nothing traps.
package enum TextutilConversion {
    /// The launch must distinguish native readers' damage from a child that could
    /// not start, exited early or produced no output. Import retains its usual error.
    @TaskLocal package static var distinguishesHelperFailure = false

    /// A helper's failure gives the launch no assurance that the file is damaged.
    package struct HelperFailure: Error {}

    /// The app's converter, once installed (`install(_:)`); nil before.
    private static let installed = OSAllocatedUnfairLock<(any TextutilConverting)?>(initialState: nil)

    /// Sets the converter every conversion of the parsers goes through: the
    /// app's (`TextutilConverter.ForParsers`), once, at launch
    /// (`LaunchSeams.install()`).
    package static func install(_ converter: any TextutilConverting) {
        installed.withLockUnchecked { $0 = converter }
    }

    /// The converter installed now, or nil before the app installs one.
    package static var installedConverter: (any TextutilConverting)? {
        installed.withLockUnchecked { $0 }
    }

    /// What textutil writes, as `kind`, from the document at `source`, read
    /// as `format`, by the installed converter, which says how it runs.
    /// `folder` holds the hidden file textutil writes.
    /// - Throws: what the converter throws: `FileImportError.noTextToRead`,
    ///   `DocumentTooLargeError`, `TextutilConverter.Failure`,
    ///   `ImportCancelled`, or `CancellationError`. Before the app installs
    ///   one, `TextutilConverter.Failure.unreadable(format)`.
    package static func convert(
        _ source: URL,
        as format: TextutilInputFormat,
        to kind: TextutilConverter.Output,
        workingIn folder: URL
    ) throws -> String {
        try convert(source, as: format, to: kind, workingIn: folder, by: installedConverter)
    }

    /// The conversion by `converter`; with none, the failure of a document
    /// textutil cannot read, after one debug log line that names the format
    /// and what was asked for, never the file. The installed converter's way
    /// in, and a test's, which passes its own or none.
    package static func convert(
        _ source: URL,
        as format: TextutilInputFormat,
        to kind: TextutilConverter.Output,
        workingIn folder: URL,
        by converter: (any TextutilConverting)?
    ) throws -> String {
        do {
            guard let converter else {
                DiagnosticLog.event(.import, "TEXTUTIL_CONVERTER_MISSING: \(format.rawValue) to \(kind.conversionName): no textutil converter is installed")
                throw TextutilConverter.Failure.unreadable(format)
            }
            return try converter.convert(source, as: format, to: kind, workingIn: folder)
        } catch TextutilConverter.Failure.unreadable where distinguishesHelperFailure {
            throw HelperFailure()
        }
    }
}

/// What runs textutil for the parsers: the app's converter
/// (`TextutilConverter.ForParsers`), installed at launch
/// (`TextutilConversion.install(_:)`).
package protocol TextutilConverting: Sendable {
    /// What textutil writes, as `kind`, from the document at `source`, read
    /// as `format`, with its hidden file in `folder`.
    func convert(
        _ source: URL,
        as format: TextutilInputFormat,
        to kind: TextutilConverter.Output,
        workingIn folder: URL
    ) throws -> String
}
