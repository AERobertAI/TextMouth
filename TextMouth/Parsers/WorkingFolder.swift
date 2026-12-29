import Foundation
import TextMouthBase

/// The folder a step that needs hidden files of its own works in: the braille
/// readers' translation, and the check of one of this Mac's braille tables
/// chosen in Settings (`MacBrailleTableCheck`).
package enum WorkingFolder {

    /// How the name of a working folder in the temporary directory begins; a
    /// UUID follows. The launch sweep finds leftovers by it.
    package static let namePrefix = "TextMouth-work-"

    /// The folder the working folders outside a staged package are made in:
    /// the temporary directory, unless a test binds a folder of its own with
    /// `WorkingFolder.$root.withValue(_:operation:)`, so that its scan for
    /// leftovers never meets another build's files. Like
    /// `DocumentByteLimit.current`, it is read on the caller's thread, before
    /// any hop.
    @TaskLocal package static var root: URL = FileManager.default.temporaryDirectory

    /// Runs `body` with the folder to work in for the file at `url`. When the
    /// file is in a staged package (an import in progress) that is the
    /// package, so the hidden files go with it should the import fail or be
    /// cancelled. Otherwise it is a new folder (`temporary(_:)`): neither a
    /// library package (perhaps in a cloud folder) nor the folder of a file
    /// being imported ever receives one.
    package static func beside<Output>(_ url: URL, _ body: (URL) throws -> Output) throws -> Output {
        let parent = url.deletingLastPathComponent()
        if PackageFileNames.isStagedPackageName(parent.lastPathComponent) {
            #if os(macOS)
            // Terminal did not create this folder, whatever its name.
            if TextMouthRuntime.readsStandaloneFile { return try temporary(body) }
            #endif
            return try body(parent)
        }
        return try temporary(body)
    }

    /// Runs `body` with a new folder in `root`, removed afterwards: the
    /// working folder outside a staged package, and of work with no file of
    /// its own.
    package static func temporary<Output>(_ body: (URL) throws -> Output) throws -> Output {
        let folder = root.appendingPathComponent(namePrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder)
    }
}
