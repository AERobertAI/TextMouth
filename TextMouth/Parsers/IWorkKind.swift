import Foundation

/// Which of Apple's three apps wrote a document.
enum IWorkKind: Equatable, Sendable {
    case pages
    case keynote
    case numbers
}

// MARK: - From Book Format to App

extension IWorkKind {
    /// The app whose documents a book of `format` is; nil for every format
    /// that is not one of Apple's three.
    init?(_ format: BookFormat) {
        switch format {
        case .iworkPages: self = .pages
        case .iworkKeynote: self = .keynote
        case .iworkNumbers: self = .numbers
        default: return nil
        }
    }
}
