import Foundation

/// Which of Apple's three apps wrote a document.
enum IWorkKind: Equatable, Sendable {
    case pages
    case keynote
    case numbers
}
