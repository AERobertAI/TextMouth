import Foundation
@testable import TextMouth
@testable import TextMouthParsers

/// Keeps the hosted test root's substitutions.json as each test found it.
///
/// An injected `TextSubstitutionService` saves to that same file, so a test
/// that changes rules records the file first and puts it back afterwards.
/// The hosted app's shared rules stay in memory and never reread the file.
struct SubstitutionFileSandbox {
    /// Raised when the rules file is not inside the isolated test root.
    struct UnisolatedRulesFile: Error {
        let path: String
    }

    /// substitutions.json in the hosted test root.
    let url: URL
    /// The file's bytes when captured, or nil when it did not exist.
    private let originalData: Data?

    /// Records the rules file, refusing to touch one outside the temporary
    /// directory where hosted tests keep their isolated data root.
    static func capture() throws -> SubstitutionFileSandbox {
        let url = TextMouthPaths.substitutionsFile
        guard url.path.hasPrefix(FileManager.default.temporaryDirectory.path) else {
            throw UnisolatedRulesFile(path: url.path)
        }
        return SubstitutionFileSandbox(url: url, originalData: try? Data(contentsOf: url))
    }

    /// Whether a rules file exists now.
    var hasSavedRules: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// The rules as last saved, in saved order.
    func savedRules() throws -> [SubstitutionRule] {
        try JSONDecoder().decode([SubstitutionRule].self, from: Data(contentsOf: url))
    }

    /// Deletes the rules file, so a test can tell whether anything saves.
    func removeSavedRules() throws {
        if hasSavedRules {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Puts back the original bytes, or removes the file if there was none.
    func restore() {
        if let originalData {
            try? originalData.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
