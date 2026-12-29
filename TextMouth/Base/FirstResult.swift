import Foundation

extension Sequence {
    /// The first value that `transform` gives for an element of the sequence, or nil when it gives none. It is asked once for
    /// each element up to that one, and for none after it.
    ///
    /// `lazy.compactMap(_:).first` asks a second time for the element it takes. Where the answer can change in between, as
    /// about a file that is being deleted or downloaded, the second is nil and the app stops at it. And a search that calls
    /// itself doubles its work with each level it goes down.
    package func firstResult<Value>(_ transform: (Element) throws -> Value?) rethrows -> Value? {
        for element in self {
            if let value = try transform(element) { return value }
        }
        return nil
    }
}
