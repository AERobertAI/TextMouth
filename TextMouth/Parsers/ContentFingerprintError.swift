import Foundation

/// Why an item has no content fingerprint.
enum ContentFingerprintError: LocalizedError, Equatable {
    /// The item is a folder, a symbolic link, or something else that is not
    /// a regular file.
    case notARegularFile

    var errorDescription: String? {
        switch self {
        case .notARegularFile:
            return "The item is a folder or link rather than a file."
        }
    }
}
