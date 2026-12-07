import Foundation
import SwiftSoup

// MARK: - Walking a Page

/// Walks a page's elements directly, in document order, as
/// `HTMLToMarkdownConverter` walks a document, rather than through a
/// SwiftSoup selector, whose cached results hold on to the document.
package enum FeedHTMLWalk {
    /// Visits `root` and every element inside it, depth first in document
    /// order, until `visitor` returns false.
    package static func visit(_ root: Element, _ visitor: (Element) -> Bool) {
        var elements: [Element] = [root]
        while let element = elements.popLast() {
            guard visitor(element) else { return }
            // Children are visited before later siblings, first child first.
            elements.append(contentsOf: element.children().array().reversed())
        }
    }

    /// The first element inside `root`, or `root` itself, whose tag is
    /// `tag`, in document order.
    package static func first(_ tag: String, in root: Element) -> Element? {
        var found: Element?
        visit(root) { element in
            if element.tagName().lowercased() == tag {
                found = element
                return false
            }
            return true
        }
        return found
    }
}
